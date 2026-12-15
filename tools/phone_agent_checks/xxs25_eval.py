"""Synthetic desktop comparison. Use --list to check counts without contacting a model."""
import argparse
from collections import Counter
import dataclasses
import hashlib
import json
import queue
import subprocess
import threading
import uuid
import re
import sys
import time
import urllib.request

if __package__:
    from . import xxs_twenty_report as frozen, xxs_stream_eval as stream
else:
    import xxs_twenty_report as frozen
    import xxs_stream_eval as stream

ROOT = stream.bench.ROOT
BASE = ROOT / ".build/eval25"
GROUPS = ("classic", "everyday", "tools", "long", "missing", "recovery")
SYSTEM = "Svar på dansk."
PROTOCOL = 2
OPTIONS = dict(stream.XXS25_OPTIONS)
OPEN_HASH = "00ac9b289c7cd0f2b9a63ba838835ade10dc149ccca55c0983ee1c305cb8b4e3"


def groups(selected):
    if "classic" in selected:
        yield "classic", [(name, case) for name, cases in frozen.suites().items() for case in cases]
    if set(selected) - {"classic"}:
        if __package__:
            from . import xxs25_cases
        else:
            import xxs25_cases
        batches = xxs25_cases.groups()
        if digest([dataclasses.asdict(c) for cases in batches.values() for c in cases]) != OPEN_HASH:
            raise ValueError("Open scenarios or checks changed")
        for group, cases in batches.items():
            if group in selected:
                yield group, [("new", case) for case in cases]


def raw_input(fixture):
    parts = [fixture["goal"]]
    if fixture["context"]:
        parts.append(fixture["context"])
    for name, body in fixture.get("sourceFiles", {}).items():
        parts.append(name + "\n" + body)
    if "mailFixture" in fixture:
        for msg in fixture["mailFixture"]["messages"]:
            parts.append("\n".join(msg[field] for field in ("date", "sender", "subject", "body")))
    if "cardFixture" in fixture:
        parts.append(json.dumps(fixture["cardFixture"], ensure_ascii=False))
    return ["\n\n".join(parts)] + ([fixture["correction"]] if fixture.get("correction") else []) + fixture.get("furtherCorrections", [])


def raw(local, fixture, trace):
    history, answers = [], []
    for prompt in raw_input(fixture):
        event = dict(prompt=prompt, instructions=SYSTEM, history=list(history))
        # Match the structured run's sampling settings, remove only the JSON
        # format, agent instructions and access to tools.
        turn = stream.streamed_call(local, event, plain_options=OPTIONS)
        trace.append(turn)
        answers.append(turn["answer"])
        if not answers[-1]:
            break
        history += [dict(role="user", content=prompt), dict(role="assistant", content=answers[-1])]
    return answers


def content(case, answers):
    if not answers or len(answers) != len(raw_input(case.fixture)) or not all(a.strip() for a in answers):
        return False
    if getattr(case, "edits", ()):
        expected = [next(iter(case.fixture["sharedFileBodies"].values()))]
        for old, new in case.edits:
            expected.append(expected[-1].replace(old, new))
        return all(a.strip() == e or a.partition("\n\n")[2].strip() == e for a, e in zip(answers, expected, strict=True))
    if not case.cues or case.fixture.get("cardFixture"):
        return None
    return (all(re.search(s, answers[-1], re.I) for s in case.cues)
            and not any(re.search(s, answers[-1], re.I) for s in case.avoid))


def digest(data):
    return hashlib.sha256(json.dumps(data, sort_keys=True).encode()).hexdigest()


class Probe:
    """One offline Docker container, a fresh Swift process and database per task."""
    def __init__(self, binary):
        self.binary = binary
        self.proc = None
        self.name = "fadedai-eval-" + uuid.uuid4().hex[:12]

    def start(self):
        # Shell reads one control line only after the previous process exits.
        # The probe reads fixture + replies directly from the same stdin.
        cmd = ["docker", "run", "--pull=never", "--rm", "--name", self.name, "--network", "none",
               "-i", "--mount", f"type=bind,source={self.binary},target=/out,readonly",
               "-e", "LD_LIBRARY_PATH=/out", "swift:6.2.1-bookworm", "sh", "-c",
               'while read -r op; do [ "$op" = run ] || exit 1; /out/PhoneAgentEval real-model || exit 2; echo done; done']
        proc = subprocess.Popen(cmd, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                stderr=subprocess.DEVNULL, text=True, encoding="utf-8", bufsize=1)
        proc.stdin.reconfigure(newline="\n")  # Windows CRLF would corrupt the shell control line
        self.proc = proc
        self.events = queue.Queue()

        def read_events():
            for line in proc.stdout:
                self.events.put(line)
            self.events.put("")
        threading.Thread(target=read_events, daemon=True).start()

    def send(self, value):
        self.proc.stdin.write(value + "\n")
        self.proc.stdin.flush()

    def run(self, local, fixture, trace):
        if self.proc is None:
            self.start()
        self.send("run")
        self.send(json.dumps({**fixture, "compactProfile": True}))
        while True:
            line = self.events.get(timeout=90)
            if not line:
                raise RuntimeError("Probe stopped without result")
            event = json.loads(line)
            if event["event"] == "result":
                if self.events.get(timeout=15).strip() != "done":
                    raise RuntimeError("Probe did not complete")
                return event
            if event["event"] != "model" or len(trace) >= 96:
                raise RuntimeError("Unexpected event or excessive model requests")
            turn = stream.streamed_call(local, event, structured_options=OPTIONS)
            trace.append(turn)
            self.send(json.dumps(stream.bench.probe_reply(turn)))

    def close(self):
        if self.proc is not None:
            try:
                self.proc.stdin.close()
                self.proc.wait(timeout=5)
            except (OSError, subprocess.TimeoutExpired):
                self.proc.kill()
                self.proc.wait()
                subprocess.run(["docker", "rm", "-f", self.name], capture_output=True, timeout=15)
            self.proc.stdout.close()
            self.proc = None


def evidence(suite, case, result, trace):
    if suite == "new":
        if __package__:
            from . import xxs25_cases as checks
        else:
            import xxs25_cases as checks
    else:
        checks = {"classic": stream.bench, "fresh": stream.fresh, "extra": frozen.previous.xxs_extra,
                  "language": frozen.xxs_language, "twenty": frozen.xxs_twenty}[suite]
    row = checks.assess(case, result, trace)
    allowed = set(case.required + case.optional)
    if allowed:
        allowed.update(("tool_help", "receipt_read"))
    unexpected = [t for t in result["tools"] if t not in allowed]
    pending = case.missing and not case.fixture.get("correction")
    paused = bool(case.fixture.get("pauseAfterTool"))
    resumed = paused and all(result["resumeChecks"].get(k) is True for k in (
        "stoppedWithDurableReceipt", "sameCheckpointAfterReopen", "receiptsRetainedExactlyOnce"))
    verified = bool(case.required and result["verified"] and row["toolsPassed"])
    passed = row["passed"] and not unexpected and (not pending or result["state"] == "needsHelp") and (
        not paused or resumed) and (not case.required or verified)
    return dict(passed=int(passed), originalPassed=int(row["passed"]), unexpected=len(unexpected),
                unrequestedProposals=sum(t not in allowed for t in row["modelCalls"]),
                verifiedTools=int(verified), directVerified=int(verified and row["directVerified"]),
                toolCalls=len(result["tools"]), resumed=int(resumed), resumedPassed=int(resumed and passed),
                pending=int(pending and result["state"] == "needsHelp"),
                planningTurns=row["plannerRequests"])


def measure(mode, suite, case, local, probe):
    started = time.monotonic()
    trace = []
    observed = {}
    counts = Counter(measured=1, toolTasks=int(bool(case.required)), interruptions=int(bool(case.fixture.get("pauseAfterTool"))),
                     needsInput=int(bool(case.missing and not case.fixture.get("correction"))),
                     textMeasured=int(bool(case.cues or getattr(case, "edits", ())) and "cardFixture" not in case.fixture),
                     textPassed=0, errors=0)
    if not case.required:
        counts.update(noToolTextPassed=0, noToolTextMeasured=counts["textMeasured"])
    if mode == "agent":
        counts.update(passed=0, unexpected=0, resumed=0, resumedPassed=0)
    try:
        if mode == "raw":
            answers = raw(local, case.fixture, trace)
        else:
            observed = probe.run(local, case.fixture, trace)
            counts.update(evidence(suite, case, observed, trace))
            answers = [s["answer"] or s["message"] for s in observed["stages"]]
            if suite == "new" and "document_create" in case.required and not case.edits:
                answers = [s.partition("\n\n")[2] for s in answers]
        text = counts["textMeasured"] and content(case, answers)
        counts["textPassed"] = int(bool(text))
        if not case.required:
            counts["noToolTextPassed"] = int(bool(text))
    except Exception as error:
        counts["errors"] = 1
        observed = {"error": type(error).__name__}
        if mode == "agent":
            counts["passed"] = 0
    counts.update(modelTurns=len(trace), truncatedTurns=sum(t["doneReason"] == "length" for t in trace),
                  milliseconds=round((time.monotonic()-started)*1000))
    return counts, observed, trace


def totals(batches):
    combined = Counter()
    for metrics in batches.values():
        combined.update(metrics)
    return dict(combined)


def save(file, obj):
    tmp = file.with_suffix(".tmp")
    tmp.write_text(json.dumps(obj, indent=2, ensure_ascii=False), encoding="utf-8")
    tmp.replace(file)


def protected(suite, case):
    return suite == "language" or suite == "twenty" and frozen.xxs_twenty.group(case) == "blind"


def execute(args, cases):
    folder = BASE / args.tag
    config = dict(model=stream.MODEL, options=OPTIONS, protocol=PROTOCOL, mode=args.mode,
                  system=SYSTEM, think=False, selected=len(cases), stream=True,
                  selection=digest([(group, suite, dataclasses.asdict(c)) for group, suite, c in cases]))
    probe = None
    if args.mode == "agent":
        binary = (ROOT / args.binary_dir).resolve()
        exe = (binary / "PhoneAgentEval").resolve()
        if not binary.is_relative_to((ROOT / ".build").resolve()) or exe.parent != binary:
            raise ValueError("Expected local probe under .build/")
        with exe.open("rb") as file:
            config["probeSHA256"] = hashlib.file_digest(file, "sha256").hexdigest()
        probe = Probe(binary)
    folder.mkdir(parents=True, exist_ok=args.resume)
    report = folder / "report.json"
    batches = {}
    start = 0
    if args.resume:
        prior = json.loads(report.read_bytes())
        if config != prior["config"]:
            raise ValueError("Run settings changed")
        batches = prior["groups"]
        if totals(batches) != prior["summary"]:
            raise ValueError("Totals differ from checkpoint")
        start = totals(batches).get("measured", 0)
        if {g: r["measured"] for g, r in batches.items()} != dict(Counter(g for g, _, _ in cases[:start])):
            raise ValueError("Invalid checkpoint")
    local = urllib.request.build_opener(urllib.request.ProxyHandler({}), stream.NoRedirect())
    try:
        for i, (group, suite, case) in enumerate(cases[start:], start):
            counts, result, trace = measure(args.mode, suite, case, local, probe)
            if args.details and not protected(suite, case):
                save(folder / f"open-{i:04d}.json", dict(key=case.key, counts=counts, result=result, trace=trace))
            batch = Counter(batches.get(group, {}))
            batch.update(counts)
            batches[group] = dict(batch)
            save(report, dict(config=config, groups=batches, summary=totals(batches), complete=i+1 == len(cases)))
            if (i+1) % 10 == 0:
                print(f"{i+1}/{len(cases)}", flush=True)
            if counts["errors"]:
                print("Error recorded", result["error"], flush=True)
                break
    finally:
        if probe:
            probe.close()
    print(json.dumps(totals(batches)), flush=True)
    return int(bool(totals(batches)["errors"]) or totals(batches)["measured"] != len(cases))


def compare(tags):
    reports = [json.loads((BASE / t / "report.json").read_bytes()) for t in tags]
    configs = [r["config"] for r in reports]
    keys = ("selection", "selected", "protocol", "options", "model", "think", "stream", "system")
    for report in reports:
        if not report["complete"] or totals(report["groups"]) != report["summary"] or (
            report["summary"]["measured"] != configs[0]["selected"]
        ) or any(report["config"][k] != configs[0][k] for k in keys):
            raise ValueError("Need complete matching selections and settings")
    for tag, report in zip(tags, reports):
        print(tag, report["config"]["mode"], report["config"].get("probeSHA256", "no tools"))
        for name, metrics in report["groups"].items():
            print(name, json.dumps(metrics))
        for name, metrics in (("known", report["groups"].get("classic", {})),
                              ("new", totals({k: v for k,v in report["groups"].items() if k != "classic"}))):
            if metrics:
                print(name, "text", metrics["textPassed"], "/", metrics["textMeasured"])
                if "passed" in metrics:
                    full = metrics["measured"] == (300 if name == "known" else 650)
                    print(name, "agent", metrics["passed"], "/", metrics["measured"], ">=95%",
                          full and metrics["passed"]*100 >= metrics["measured"]*95 and not metrics["errors"])
    # Optional paired analysis only on the open pilot with complete detail files.
    if configs[0]["selected"] == 30:
        all_cases = [(g, s, c) for g, cases in groups(GROUPS) for s, c in cases]
        sample = pilot(all_cases)
        if configs[0]["selection"] == digest([(g,s,dataclasses.asdict(c)) for g,s,c in sample]):
            counts = Counter()
            for i, (_, _, case) in enumerate(sample):
                paths = [BASE / t / f"open-{i:04d}.json" for t in tags]
                if not all(p.is_file() for p in paths):
                    break
                a, b = [json.loads(p.read_bytes()) for p in paths]
                if a["key"] != case.key or b["key"] != case.key:
                    raise ValueError("Inconsistent pilot reports")
                delta = b["counts"]["textPassed"] - a["counts"]["textPassed"]
                counts[{-1: "regressed", 0: "unchanged", 1: "improved"}[delta]] += 1
            else:
                print("Paired text checks", dict(counts))
    print("Raw sees synthetic sources directly, without tools. Text checks are partial. "
          "Agent outcomes additionally require execution evidence. Desktop only.")
    return 0


def pilot(cases):
    # Fixed before measurement. Open cases only. Include dependencies, pending
    # input, edits, a resumed task and untrusted text in the paired sample.
    positions = dict(classic=(1, 4, 8, 10, 12), everyday=(1, 24, 48, 71, 93, 115, 137),
                     tools=(1, 20, 38, 56, 73), long=(1, 45, 99),
                     missing=(1, 24, 48, 79, 100), recovery=(1, 24, 45, 68, 100))
    seen = Counter()
    selected = []
    for group, suite, case in cases:
        seen[group] += 1
        if seen[group] in positions[group]:
            selected.append((group, suite, case))
    if len(selected) != 30 or not all(c.cues or getattr(c, "edits", ()) for _, _, c in selected):
        raise ValueError("Unexpected pilot selection")
    return selected


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--group", action="append", choices=GROUPS)
    parser.add_argument("--tag")
    parser.add_argument("--offset", type=int, default=0)
    parser.add_argument("--limit", type=int)
    parser.add_argument("--resume", action="store_true")
    parser.add_argument("--list", action="store_true")
    parser.add_argument("--mode", choices=["agent", "raw"])
    parser.add_argument("--binary-dir", default=".build/xxs-eval")
    parser.add_argument("--pilot", action="store_true")
    parser.add_argument("--details", action="store_true", help="Save per-task traces for open cases only")
    parser.add_argument("--compare", nargs=2, metavar=("BEFORE", "AFTER"))
    parser.add_argument("--temperature",type=float,choices=(0.2,0.7),default=0.2)
    args = parser.parse_args()
    OPTIONS["temperature"] = args.temperature
    if args.compare:
        if not all(re.fullmatch(r"[a-zA-Z0-9][a-zA-Z0-9_-]{0,60}", tag) for tag in args.compare):
            parser.error("Invalid tags")
        return compare(args.compare)
    cases = [(group, s, c) for group, batch in groups(args.group or GROUPS) for s, c in batch]
    if args.pilot:
        cases = pilot(cases)
    if args.offset < 0 or args.offset >= len(cases) or args.limit is not None and args.limit < 1:
        parser.error("Invalid selection")
    cases = cases[args.offset:][:args.limit]
    if any(protected(s, c) for _, s, c in cases) and sum(g == "classic" for g, _, _ in cases) != 300:
        parser.error("Held-out cases require the whole classic group")
    if args.list:
        print(dict(Counter(g for g, _, _ in cases)))
        return 0
    if not args.mode or not re.fullmatch(r"[a-zA-Z0-9][a-zA-Z0-9_-]{0,60}", args.tag or ""):
        parser.error("Provide --mode and a valid --tag")
    return execute(args, cases)


if __name__ == "__main__":
    sys.exit(main())
