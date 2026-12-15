"""Summarise the frozen 300 tasks; do not combine targeted retests.

Run from repository root with five complete tags in this order:
python -B tools/phone_agent_checks/xxs_twenty_report.py classic43 fresh50 extra57 language16 twenty134
No prompts or model replies are printed. Desktop results only.
"""
import argparse
from collections import Counter
import json
import math
import re
from statistics import median

if __package__:
    from . import xxs_swarm_report as previous, xxs_language, xxs_twenty, xxs_stream_eval
else:
    import xxs_swarm_report as previous
    import xxs_language
    import xxs_twenty
    import xxs_stream_eval


def suites():
    return {
        "classic": [*previous.bench.cases(), *previous.eight_unseen.extra_cases(previous.bench.Case)],
        "fresh": previous.xxs_fresh.cases(),
        "extra": previous.xxs_extra.cases(),
        "language": xxs_language.cases(),
        "twenty": xxs_twenty.cases(),
    }


def _score(rows):
    return [sum(r["passed"] for r in rows), len(rows)]


def aggregate(classic, fresh, extra, language, twenty):
    groups = suites()
    index = {case.key: case for cases in groups.values() for case in cases}
    counts = Counter(xxs_twenty.group(case) for case in index.values())
    if len(index) != 300 or len(counts) != 6 or set(counts.values()) != {50}:
        raise ValueError("The fixed evaluation groups have changed.")
    if not re.fullmatch(r"[a-f0-9]{64}", classic["binarySHA256"]):
        raise ValueError("Missing or invalid probe digest.")
    if classic["model"] != xxs_stream_eval.MODEL or classic["options"] != xxs_stream_eval.OPTIONS:
        raise ValueError("Expected the XXS model and frozen compact profile.")
    all_rows = []
    results = {}
    for (name, cases), data in zip(groups.items(), (classic, fresh, extra, language, twenty), strict=True):
        if any(data[key] != classic[key] for key in ("binarySHA256", "options", "model")):
            raise ValueError("All five runs must use the same probe, settings and model.")
        if name != "classic" and (data.get("stream") is not True or data.get("think") is not False
                                 or data.get("suite") != name or data.get("selected") != len(cases)):
            raise ValueError("Wrong suite, settings or count.")
        rows = previous.full_set(data, cases)
        for row in rows:
            case = index[row["id"]]
            if row["passed"] and (row.get("failedChecks") or "error" in row):
                raise ValueError("A failed check cannot be reported as a successful task.")
            if name == "twenty" and "error" not in row:
                if row.get("category") != xxs_twenty.group(case) or row.get("focus") != case.focus:
                    raise ValueError("Holdout or evaluation labels differ from the frozen set.")
        results[name] = _score(rows)
        all_rows.extend(rows)
    def matching(test):
        return [row for row in all_rows if test(index[row["id"]])]
    def disallowed(field):
        flagged = []
        for row in all_rows:
            case = index[row["id"]]
            allowed = set(case.required + case.optional)
            if allowed:
                allowed.update(("tool_help", "receipt_read"))
            if set(row.get(field, [])) - allowed:
                flagged.append(row["id"])
        return flagged

    sections = {group: _score(matching(lambda case: xxs_twenty.group(case) == group))
                for group in sorted(counts)}
    paused = matching(lambda case: case.fixture.get("pauseAfterTool"))
    corrected = matching(lambda case: case.fixture.get("correction"))
    tools = matching(lambda case: case.required)
    measured = sorted(r["seconds"] for r in all_rows)
    errors = [r["id"] for r in all_rows if r.get("error")]
    missing = [r["id"] for r in all_rows if "executed" not in r]
    return {
        "model": classic["model"], "probeSHA256": classic["binarySHA256"],
        "all": _score(all_rows), "groups": sections, "suites": results,
        "inclMultipleSteps": _score(matching(lambda case: case.multiple)),
        "corrections": _score(corrected),
        "reopened": [sum(bool(r.get("resumed")) for r in paused), len(paused)],
        "completedAfterInterrupt": [sum(bool(r.get("resumed")) and r["passed"] for r in paused), len(paused)],
        "toolsAndReceipts": [sum(bool(r.get("toolsPassed")) for r in tools), len(tools)],
        "directModelChoicesWithReceipts": [sum(bool(r.get("directVerified")) for r in tools), len(tools)],
        "unrequestedToolProposals": disallowed("modelCalls"),
        "unrequestedToolExecutions": disallowed("executed"),
        "unmeasuredExecutions": missing,
        "truncatedTurns": sum(r.get("truncatedTurns", 0) for r in all_rows),
        "medianSeconds": round(median(measured), 2),
        "p95Seconds": round(measured[math.ceil(0.95 * len(measured)) - 1], 2),
        "errors": errors,
        "failed": [r["id"] for r in all_rows if not r["passed"]],
        "scope": ("Local desktop XXS on synthetic data. Missing and error rows count as failures. "
                  "Memory covers corrections and stored workspace context. "
                  "The holdout is separate from the other five groups. No live permissions, "
                  "iPhone operation or semantic accuracy can be certified by the score."),
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("tags", nargs=5, metavar="TAG")
    args = parser.parse_args()
    root = previous.bench.ROOT / ".build/eight-reports"
    if not all(re.fullmatch(r"[a-zA-Z0-9][a-zA-Z0-9_.-]{0,80}", tag) for tag in args.tags):
        parser.error("Expected five local run labels.")
    reports = (json.loads((root / tag / "report.json").read_bytes()) for tag in args.tags)
    print(json.dumps(aggregate(*reports), ensure_ascii=False, indent=2))


if __name__ == "__main__":
    main()
