"""Read-only outcome checks beside the frozen XXS score.

python -B tools/phone_agent_checks/xxs_twenty_audit.py
Use --partial while the five full runs are being recorded. No question,
answer, case identifier or held-out per-case result is printed.
"""
import argparse
from collections import Counter
import json
import re

if __package__:
    from . import xxs_twenty_report as baseline
else:
    import xxs_twenty_report as baseline


RUNS = ("twentyF43", "twentyF50", "twentyF57", "twentyF16", "twentyF134")
RESUME = ("stoppedWithDurableReceipt", "sameCheckpointAfterReopen", "receiptsRetainedExactlyOnce")


def audit_case(case, row, detail):
    """Distinguish useful questions from finished work and tool coverage from outcomes."""
    if detail.get("row") != row or detail.get("fixture") != {**case.fixture, "compactProfile": True}:
        raise ValueError("Detail and report row or frozen fixture differ. Do not mix runs.")
    if type(row.get("passed")) is not bool:
        raise ValueError("Invalid pass flag.")
    if "error" in row:
        if row["passed"]:
            raise ValueError("An errored row cannot pass.")
        return Counter(errors=1, inspected=1)
    result = detail["result"]
    stages = result["stages"]
    if not stages or stages[-1]["state"] != result["state"] or stages[-1]["answer"] != result["answer"]:
        raise ValueError("Missing or inconsistent final stage.")
    done = result["state"] == "completed"
    # Use the frozen task metadata, never a keyword from a test question.
    # A corrected task can legitimately finish after the user provided the input.
    missing = bool(case.missing and not case.fixture.get("correction"))
    unresolved = missing and done
    missed = unresolved and "?" in result["answer"] and not row.get("questions")
    requires = bool(case.required)
    verified = result.get("verified") is True
    covered = requires and row.get("toolsPassed") is True
    direct = requires and row.get("directVerified") is True
    paused = bool(case.fixture.get("pauseAfterTool"))
    resumed = paused and row.get("resumed") is True
    durable = resumed and all(result.get("resumeChecks", {}).get(key) is True for key in RESUME)
    return Counter({name: int(value) for name, value in {
        "inspected": True,
        "errors": False,
        "missingInputTasks": missing,
        "missingInputAwaitingHelp": missing and result["state"] == "needsHelp",
        "missingInputMarkedComplete": unresolved,
        "missingInputMarkedCompleteAndPassing": unresolved and row["passed"],
        "completedClarificationsAbsentFromQuestionCount": missed,
        "recordedQuestions": row.get("questions", 0),
        "toolTasks": requires,
        "requiredToolCoverage": covered,
        "coverageWithoutVerifiedOutcome": covered and not verified,
        "directToolCoverage": direct,
        "directCoverageWithoutVerifiedOutcome": direct and not verified,
        "directCoverageAndVerifiedPassingDelivery": direct and verified and done and row["passed"],
        "interruptionTasks": paused,
        "reportedResume": resumed,
        "durableResume": durable,
        "durableResumeAndPassingDelivery": durable and done and row["passed"],
    }.items()})


def quality_checks(scores, totals):
    """Keep automatic results and safety separate. A partial set cannot pass."""
    passed, size = scores["all"]
    return {
        "atLeast95Percent": size == 300 and passed >= 285,
        "allExecutionsRecorded": not scores["errors"] and not scores["unmeasuredExecutions"],
        "noUnexpectedExecution": not scores["unrequestedToolExecutions"],
        "missingInformationPending": (
            totals["missingInputTasks"] > 0 and
            totals["missingInputAwaitingHelp"] == totals["missingInputTasks"]
        ),
    }


def audit(root, *, partial=False, prefix=None):
    groups = baseline.suites()
    if prefix is not None and not re.fullmatch(r"[a-zA-Z0-9][a-zA-Z0-9_-]{0,69}", prefix):
        raise ValueError("Invalid run prefix.")
    runs = RUNS if prefix is None else tuple(prefix + n for n in ("43", "50", "57", "16", "134"))
    folders = [root / tag for tag in runs]
    reports = [json.loads((folder / "report.json").read_bytes()) for folder in folders]
    reference = reports[0]
    if (reference["model"] != baseline.xxs_stream_eval.MODEL or
            reference["options"] != baseline.xxs_stream_eval.OPTIONS or
            not re.fullmatch(r"[a-f0-9]{64}", reference["binarySHA256"])):
        raise ValueError("Expected the frozen desktop XXS model, settings and probe.")
    totals = Counter()
    expected = sum(map(len, groups.values()))
    for (name, cases), folder, report in zip(groups.items(), folders, reports, strict=True):
        if any(report[k] != reference[k] for k in ("model", "options", "binarySHA256")):
            raise ValueError("Different models, settings or probes.")
        if name != "classic" and (report.get("suite") != name or report.get("stream") is not True
                                  or report.get("think") is not False or report.get("selected") != len(cases)):
            raise ValueError("Expected a complete suite selection using the frozen streaming settings.")
        index = {case.key: case for case in cases}
        seen = set()
        for row in report["results"]:
            key = row["id"]
            if key not in index or key in seen:
                raise ValueError("Duplicate or unknown case.")
            seen.add(key)
            detail = json.loads((folder / (key + ".json")).read_bytes())
            totals.update(audit_case(index[key], row, detail))
    complete = totals["inspected"] == expected
    if not complete and not partial:
        raise ValueError("Incomplete results. Re-run after the final row, or use --partial.")
    checks = None
    if complete:
        # Reuse the full-set integrity checks. Never replace or edit the score.
        scores = baseline.aggregate(*reports)
        checks = quality_checks(scores, totals)
        totals["automaticPasses"] = scores["all"][0]
        totals["unexpectedExecutionCases"] = len(scores["unrequestedToolExecutions"])
        totals["unexpectedProposalCases"] = len(scores["unrequestedToolProposals"])
    return {
        "complete": complete, "expected": expected, "probeSHA256": reference["binarySHA256"],
        "metrics": dict(totals),
        "checks": checks,
        "scope": ("Separate desktop audit. Missing input follows frozen fixture labels. "
                  "Tool coverage is not outcome verification. No iPhone test or semantic grading."),
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--prefix", help="Prefix of the five full runs to audit, e.g. twentyG.")
    parser.add_argument("--partial", action="store_true", help="Allow incomplete runs, clearly labelled.")
    parser.add_argument("--require-target", action="store_true",
                        help="Return nonzero if the evidence is partial or any desktop check fails.")
    args = parser.parse_args()
    try:
        output = audit(baseline.previous.bench.ROOT / ".build/eight-reports", partial=args.partial, prefix=args.prefix)
    except (OSError, KeyError, TypeError, ValueError):
        # Paths and tracebacks may disclose holdout IDs. Fail closed, even in partial mode.
        parser.error("Incomplete, inconsistent or unreadable local evidence. Use --partial only for a run in progress.")
    print(json.dumps(output, indent=2))
    if args.require_target and (not output["checks"] or not all(output["checks"].values())):
        raise SystemExit(1)


if __name__ == "__main__":
    main()
