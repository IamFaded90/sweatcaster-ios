"""Combine two or three full XXS runs without cherry-picking or exposing source text.

python -B tools/phone_agent_checks/xxs_swarm_report.py ten-accept43 ten-accept50
python -B tools/phone_agent_checks/xxs_swarm_report.py classic43 fresh50 extra57
"""
import argparse
import json
import math
import re
import statistics
from pathlib import Path

if __package__:
    from . import agent_eight_eval as bench, eight_unseen, xxs_fresh, xxs_extra
else:
    import agent_eight_eval as bench
    import eight_unseen
    import xxs_fresh
    import xxs_extra


def full_set(data, cases):
    rows = data["results"]
    expected = {c.key for c in cases}
    if len(rows) != len(expected) or {r["id"] for r in rows} != expected:
        raise ValueError("Missing or repeated cases. A targeted retest is not a full run.")
    if any(type(r["passed"]) is not bool or not math.isfinite(r["seconds"]) or r["seconds"] < 0 for r in rows):
        raise ValueError("Invalid test result")
    return rows


def aggregate(classic, fresh, extra=None):
    streams = [fresh] if extra is None else [fresh, extra]
    digest = classic["binarySHA256"]
    if not re.fullmatch("[0-9a-f]{64}", digest) or any(
        data.get("stream") is not True or any(
            classic[key] != data[key] for key in ("binarySHA256", "model", "options")
        ) for data in streams
    ):
        raise ValueError("Use the same Swift probe, model and settings for all runs.")
    classic_cases = [*bench.cases(), *eight_unseen.extra_cases(bench.Case)]
    fresh_cases = xxs_fresh.cases()
    extra_cases = xxs_extra.cases() if extra is not None else []
    a = full_set(classic, classic_cases)
    b = full_set(fresh, fresh_cases)
    c = full_set(extra, extra_cases) if extra is not None else []
    contracts = {case.key: case for case in [*classic_cases, *fresh_cases, *extra_cases]}
    rows = a + b + c
    durations = sorted(r["seconds"] for r in rows)
    tasks = [r for r in rows if r.get("requiresTools")]
    multi = [r for r in rows if r.get("multi")]
    passed = lambda items: sum(r["passed"] for r in items)
    def first_plan_covers(row):
        plans = row.get("modelPlans", [])
        case = contracts[row["id"]]
        needed = set(case.required)
        allowed = needed.union(case.optional, ("tool_help", "receipt_read"))
        return bool(plans and needed and needed.issubset(plans[0]) and set(plans[0]).issubset(allowed))
    return {
        "model": classic["model"], "probeSHA256": digest,
        "classic": [passed(a), len(a)], "stream": [passed(b), len(b)],
        **({"extra": [passed(c), len(c)]} if extra is not None else {}),
        "all": [passed(rows), len(rows)],
        "multipleSteps": [passed(multi), len(multi)],
        "firstPlanCoversRequiredToolTypes": [sum(first_plan_covers(r) for r in multi), len(multi)],
        "anyPlanCoversRequiredToolTypes": [sum(bool(r.get("planCoversRequired")) for r in multi), len(multi)],
        "modelSelectedAllWithReceipts": [sum(bool(r.get("directVerified")) for r in tasks), len(tasks)],
        "unexpectedToolTasks": sum(data["summary"]["unexpectedToolCallsOnNoToolTasks"] for data in [classic, *streams]),
        "resumedInStream": sum(data["summary"]["resumedPassed"] for data in streams),
        "truncatedTurns": sum(r.get("truncatedTurns", 0) for r in rows),
        "medianSeconds": round(statistics.median(durations), 2),
        "p95Seconds": durations[math.ceil(0.95 * len(durations)) - 1],
        "errors": [r["id"] for r in rows if r.get("error")],
        "failed": [r["id"] for r in rows if not r["passed"]],
        "scope": "Desktop XXS, Swift probe and synthetic tools. Semantic and device review still required."
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("classic")
    parser.add_argument("stream")
    parser.add_argument("extra", nargs="?", help="Optional 57-case stream report label")
    args = parser.parse_args()
    root = Path(__file__).resolve().parents[2] / ".build" / "eight-reports"
    def report(tag):
        if not re.fullmatch(r"[a-zA-Z0-9_-]+", tag):
            parser.error("Expected a local run label")
        return json.loads((root / tag / "report.json").read_bytes())
    data = aggregate(report(args.classic), report(args.stream), report(args.extra) if args.extra else None)
    print(json.dumps(data, ensure_ascii=False, indent=2))


if __name__ == "__main__":
    main()
