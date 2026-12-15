"""Frozen, local-only XXS holdout. The private fixture set is deliberately untracked.

python -B tools/phone_agent_checks/blind25_runner.py --check
python -B tools/phone_agent_checks/blind25_runner.py --run --tag NAME --limit 30
python -B tools/phone_agent_checks/blind25_runner.py --run --tag NAME --resume

Limit is a cumulative upper bound. Only totals survive a process exit.
Transport failures leave the current case pending. No answer or error text is logged.
"""
import argparse
from collections import Counter
from contextlib import contextmanager, redirect_stderr, redirect_stdout
from dataclasses import replace
import hashlib
import json
import os
from pathlib import Path
import queue
import re
import subprocess
import sys
import threading
import time
import urllib.request
import uuid

if __package__:
    from . import xxs_stream_eval as stream, xxs_twenty as judge
else:
    import xxs_stream_eval as stream
    import xxs_twenty as judge

BUILD = (stream.bench.ROOT / ".build").resolve()
ROOT = BUILD / "blind25"
FREEZE = "5b70255da6d5c490e40410a1924b31ad3f50e49a84eb8503ddcc1afac7f29438"
TOTAL = 300
IMAGE = "swift:6.2.1-bookworm"


def require(condition):
    if not condition:
        raise ValueError("Invalid benchmark state")


def sha(path):
    with path.open("rb") as file:
        return hashlib.file_digest(file, "sha256").hexdigest()


def matches(case, text):
    return bool(text.strip()) and all(re.search(s, text, re.I) for s in case.cues) and not any(
        re.search(s, text, re.I) for s in case.avoid)


def cases():
    require(ROOT.resolve() == ROOT)
    payload = (ROOT / "frozen.json").read_bytes()
    require(hashlib.sha256(payload).hexdigest() == FREEZE)
    data = json.loads(payload)
    require(len(data) == len({row["fixture"]["goal"].casefold() for row in data}) == TOTAL)
    result = []
    for i, row in enumerate(data):
        fixture = row["fixture"]
        required = tuple(row["required"])
        edits = tuple(tuple(pair) for pair in row["edits"])
        require(fixture["compactProfile"] and fixture["goal"].strip() and row["cues"])
        require(set(fixture) <= {"compactProfile", "goal", "context", "mailFixture", "sourceFiles",
                                 "pauseAfterTool", "sharedFileBodies", "hasSharedFile", "correction",
                                 "furtherCorrections"})
        require(not fixture.get("pauseAfterTool") or fixture["pauseAfterTool"] in required[:-1])
        require(("calculator" in required) == (row["total"] is not None))
        require(("workspace_read" in required) == bool(fixture.get("sourceFiles")))
        require(("mail_read" in required) == bool(fixture.get("mailFixture")))
        require(("source_read" in required) == bool(fixture.get("sharedFileBodies")))
        if row["total"] is not None:
            require(judge.fresh.unseen._calculation_matches(row["expr"], row["total"]))
        if edits:
            before = next(iter(fixture["sharedFileBodies"].values()))
            require(len(edits) == 1 + len(fixture.get("furtherCorrections", [])))
            for old, new in edits:
                require(before.count(old) == 1 and old != new)
                before = before.replace(old, new)
            require(before == row["witness"])
        case = judge.Scenario(key=f"blind-{i+1:03}", fixture=fixture, required=required,
                              cues=tuple(row["cues"]), avoid=tuple(row["avoid"]), edits=edits,
                              missing=row["missing"], multiple=len(required) > 1, total=row["total"])
        require(matches(case, row["witness"]) and not matches(case, "¤"))
        result.append(case)
    return result


def assess(case, result, trace):
    # The benchmark normally checks title and body together. Apply anchored
    # content rules to the body only, and still check actual saved artifacts.
    save = "document_create" in case.required
    row = judge.assess(replace(case, cues=(), avoid=()) if save else case, result, trace)
    final = result["answer"]
    body = final.partition("\n\n")[2] if save else final
    if case.missing:
        body = result.get("message", "") + "\n" + body
    state = "needsHelp" if case.missing else "completed"
    stages = result["stages"]
    coherent = bool(stages and stages[-1]["state"] == result["state"] == state
                    and stages[-1]["answer"] == final)
    correct = matches(case, body)
    allowed = set(case.required)
    if allowed:
        allowed.update(("tool_help", "receipt_read"))
    unexpected = bool(set(row["executed"] + row["confirmed"] + row["directCalls"] + row["modelCalls"]) - allowed)
    tool = bool(case.required)
    verified = tool and row["toolsPassed"] and result.get("verified") is True
    passed = coherent and correct and row["passed"] and not unexpected and (not tool or verified)
    paused = bool(case.fixture.get("pauseAfterTool"))
    return Counter({name: int(value) for name, value in {
        "cases": 1, "passed": passed, "contentPassed": correct, "statusPassed": coherent,
        "unexpectedToolTasks": unexpected, "unexpectedWriteTasks": not save and bool(result["artifacts"]),
        "tools": tool, "toolsVerified": verified, "toolTasksPassed": tool and passed,
        "directVerified": verified and row["directVerified"], "toolFreePassed": not tool and passed,
        "multi": case.multiple, "multiPassed": case.multiple and passed,
        "planCovered": case.multiple and row["planCoversRequired"],
        "missing": case.missing, "missingPending": case.missing and coherent,
        "missingPassed": case.missing and passed, "paused": paused, "resumePassed": paused and passed,
        "edits": bool(case.edits), "editsPassed": bool(case.edits) and passed,
        "turns": len(trace), "truncated": row["truncatedTurns"],
        "streamedTurns": sum(t["contentChunks"] > 1 for t in trace),
        "firstContentSamples": sum(t["firstContentMs"] is not None for t in trace),
        "firstContentMsTotal": round(sum(t["firstContentMs"] or 0 for t in trace)),
    }.items()})


@contextmanager
def bridge(binary, local):
    # The shell consumes only a start marker. A new Swift process gets
    # exclusive stdin until exit. The next marker is sent after the barrier.
    name = "fadedai-private-" + uuid.uuid4().hex
    script = ('while IFS= read -r marker; do [ "$marker" = next ] || exit 2; '
              '/out/PhoneAgentEval real-model || exit 3; echo finished; done')
    cmd = ["docker", "run", "--pull=never", "--rm", "--name", name, "--network", "none",
           "--log-driver", "none", "-i", "--mount", f"type=bind,source={binary},target=/out,readonly",
           "-e", "LD_LIBRARY_PATH=/out", IMAGE, "/bin/sh", "-c", script]
    process = subprocess.Popen(cmd, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                               stderr=subprocess.DEVNULL, text=True, encoding="utf-8", bufsize=1)
    # Windows TextIO defaults to CRLF. The isolated POSIX shell matches
    # 'next' literally, so the control channel must use LF on both systems.
    process.stdin.reconfigure(newline="\n")
    replies = queue.Queue()

    def receive():
        try:
            for line in process.stdout:
                replies.put(line)
        except Exception:
            pass
        finally:
            replies.put(None)

    def invoke(case):
        trace = []
        process.stdin.write("next\n" + json.dumps(case.fixture) + "\n")
        process.stdin.flush()
        while True:
            event = json.loads(replies.get(timeout=150))
            if event["event"] == "result":
                require(replies.get(timeout=30).strip() == "finished")
                return assess(case, event, trace)
            require(event["event"] == "model" and len(trace) < 48)
            turn = stream.streamed_call(local, event, structured_options=stream.XXS25_OPTIONS)
            trace.append(turn)
            process.stdin.write(json.dumps(stream.bench.probe_reply(turn)) + "\n")
            process.stdin.flush()

    reader = threading.Thread(target=receive, daemon=True)
    reader.start()
    try:
        yield invoke
    finally:
        try:
            process.stdin.close()
            process.wait(timeout=10)
        finally:
            if process.poll() is None:
                process.kill()
                process.wait()
                subprocess.run(["docker", "rm", "-f", name], capture_output=True, timeout=15)
            reader.join(timeout=3)
            process.stdout.close()


def fingerprint(binary, local):
    require(binary.is_relative_to(BUILD) and binary != BUILD and not binary.is_relative_to(ROOT))
    exe = (binary / "PhoneAgentEval").resolve()
    require(exe.parent == binary and exe.is_file())
    with local.open("http://127.0.0.1:11434/api/tags", timeout=12) as response:
        models = [m["digest"] for m in json.load(response)["models"] if m["name"] == stream.MODEL]
    require(len(models) == 1 and re.fullmatch(r"(?:sha256:)?[0-9a-f]{64}", models[0]))
    modules = [Path(p) for p in (stream.__file__, stream.bench.__file__, judge.__file__,
               judge.extra.__file__, judge.fresh.__file__, judge.fresh.unseen.__file__, __file__)]
    return dict(binarySHA256=sha(exe), suiteSHA256=FREEZE, modelSHA256=models[0],
                evaluatorSHA256=hashlib.sha256("".join(map(sha, modules)).encode()).hexdigest(),
                model=stream.MODEL, options=stream.XXS25_OPTIONS, image=IMAGE, stream=True, think=False)


def encode(value):
    return json.dumps(value, sort_keys=True, separators=(",", ":"), allow_nan=False).encode()


def checkpoint(path, identity, counts):
    report = dict(identity=identity, summary=dict(counts), total=TOTAL,
                  complete=counts["cases"] == TOTAL, semanticReviewRequired=True)
    report["integritySHA256"] = hashlib.sha256(encode(report)).hexdigest()
    temp = path.with_suffix(".tmp")
    with temp.open("wb") as file:
        file.write(encode(report))
        file.flush()
        os.fsync(file.fileno())
    os.replace(temp, path)


def restore(path, identity):
    report = json.loads(path.read_bytes())
    require(report.pop("integritySHA256") == hashlib.sha256(encode(report)).hexdigest())
    require(report["identity"] == identity and report["total"] == TOTAL)
    counts = Counter(report["summary"])
    require(all(type(v) is int and v >= 0 for v in counts.values()))
    require(counts["passed"] <= counts["cases"] <= TOTAL)
    return counts


@contextmanager
def exclusive(directory):
    # OS-level lock releases automatically if this process is interrupted.
    with (directory / "run.lock").open("a+b") as lock:
        lock.seek(0)
        if os.name == "nt":
            import msvcrt
            msvcrt.locking(lock.fileno(), msvcrt.LK_NBLCK, 1)
        else:
            import fcntl
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        yield


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument("--check", action="store_true")
    mode.add_argument("--run", action="store_true")
    parser.add_argument("--tag")
    parser.add_argument("--binary-dir", default=".build/xxs-eval")
    parser.add_argument("--limit", type=int, default=TOTAL)
    parser.add_argument("--resume", action="store_true")
    args = parser.parse_args()
    phase = "validation"
    started = time.monotonic()
    try:
        all_cases = cases()
        if args.check:
            print(json.dumps(dict(validated=len(all_cases), suiteSHA256=FREEZE,
                                  seconds=round(time.monotonic()-started, 3))))
            return 0
        require(args.tag and re.fullmatch(r"[a-zA-Z0-9][a-zA-Z0-9_-]{0,62}", args.tag))
        require(1 <= args.limit <= TOTAL)
        local = urllib.request.build_opener(urllib.request.ProxyHandler({}), stream.NoRedirect())
        binary = (stream.bench.ROOT / args.binary_dir).resolve()
        phase = "probe or local model identity"
        identity = fingerprint(binary, local)
        phase = "checkpoint"
        directory = ROOT / ("run-" + args.tag)
        require(directory.resolve() == directory)
        directory.mkdir(exist_ok=args.resume)
        with exclusive(directory):
            path = directory / "report.json"
            if args.resume:
                counts = restore(path, identity)
            else:
                counts = Counter(cases=0, passed=0, elapsedMs=0)
                checkpoint(path, identity, counts)
            remaining = all_cases[counts["cases"]:args.limit]
            if remaining:
                phase = "isolated probe"
                with bridge(binary, local) as invoke, open(os.devnull, "w") as sink:
                    for case in remaining:
                        start = time.monotonic()
                        with redirect_stdout(sink), redirect_stderr(sink):
                            delta = invoke(case)
                        delta["elapsedMs"] = round((time.monotonic()-start)*1000)
                        counts.update(delta)
                        phase = "checkpoint"
                        checkpoint(path, identity, counts)
                        phase = "isolated probe"
                        if counts["cases"] % 25 == 0:
                            print(json.dumps(dict(completed=counts["cases"], elapsedMs=counts["elapsedMs"])),
                                  flush=True)
            print(json.dumps(dict(summary=dict(counts), complete=counts["cases"] == TOTAL,
                                  semanticReviewRequired=True)), flush=True)
            return 0
    except (Exception, KeyboardInterrupt):
        print(f"Stopped during {phase}. No private details printed.", file=sys.stderr, flush=True)
        return 2


if __name__ == "__main__":
    raise SystemExit(main())
