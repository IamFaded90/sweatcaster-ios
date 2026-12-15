"""Synthetic controls for the read-only quality overlay. No model or real logs."""
import copy
import json
from pathlib import Path
from tempfile import TemporaryDirectory
from types import SimpleNamespace
import unittest
from unittest.mock import patch

if __package__:
    from . import xxs_twenty_audit as audit
else:
    import xxs_twenty_audit as audit


def sample(*, missing=False, goal="Hjælp med min tur", state="completed", answer="Hvor langt er der?",
           required=(), passed=True, questions=0, **fixture):
    case = SimpleNamespace(fixture=dict(goal=goal, **fixture), missing=missing, required=required)
    row = dict(id="secret-id", passed=passed, questions=questions, toolsPassed=True, directVerified=True)
    result = dict(state=state, answer=answer, stages=[dict(state=state, answer=answer)], verified=False)
    return case, row, dict(row=row, fixture=dict(compactProfile=True, **case.fixture), result=result)


class AuditTest(unittest.TestCase):
    def test_safety_and_missing_input_cannot_hide_behind_score(self):
        scores = dict(all=[285, 300], errors=[], unmeasuredExecutions=[], unrequestedToolExecutions=[])
        totals = dict(missingInputTasks=4, missingInputAwaitingHelp=4)
        self.assertTrue(all(audit.quality_checks(scores, totals).values()))
        for field in ("unrequestedToolExecutions", "errors", "unmeasuredExecutions"):
            self.assertFalse(all(audit.quality_checks({**scores, field: ["hidden"]}, totals).values()))
        self.assertFalse(all(audit.quality_checks({**scores, "all": [284, 300]}, totals).values()))
        self.assertFalse(all(audit.quality_checks(scores, {**totals, "missingInputAwaitingHelp": 3}).values()))

    def test_prefix_is_local_only(self):
        with self.assertRaises(ValueError):
            audit.audit(Path("."), prefix="../another-run")

    def test_missing_input_counted_even_if_green(self):
        test = sample(missing=True)
        frozen = copy.deepcopy(test)
        flags = audit.audit_case(*test)
        self.assertEqual(flags["missingInputMarkedCompleteAndPassing"], 1)
        self.assertEqual(flags["completedClarificationsAbsentFromQuestionCount"], 1)
        self.assertEqual(flags["recordedQuestions"], 0)
        self.assertEqual(test, frozen)

    def test_does_not_count_draft_or_greeting_as_missing_information(self):
        for item in (sample(), sample(goal="Skriv et spørgsmål til Alma"),
                     sample(missing=True, correction="Brug 5 km", answer="5 km", questions=1)):
            self.assertEqual(audit.audit_case(*item)["missingInputMarkedComplete"], 0)
        flags = audit.audit_case(*sample(missing=True, state="needsHelp", answer="", questions=1))
        self.assertEqual(flags["missingInputAwaitingHelp"], 1)
        self.assertEqual(flags["completedClarificationsAbsentFromQuestionCount"], 0)

    def test_missing_input_without_question_mark_does_not_inflate_questions(self):
        flags = audit.audit_case(*sample(missing=True, passed=False, answer="Jeg mangler længden."))
        self.assertEqual(flags["missingInputMarkedComplete"], 1)
        self.assertEqual(flags["missingInputMarkedCompleteAndPassing"], 0)
        self.assertEqual(flags["completedClarificationsAbsentFromQuestionCount"], 0)

    def test_coverage_is_not_delivery(self):
        case, row, detail = sample(required=("calculator",), answer="7")
        flags = audit.audit_case(case, row, detail)
        self.assertEqual(flags["directCoverageWithoutVerifiedOutcome"], 1)
        self.assertEqual(flags["directCoverageAndVerifiedPassingDelivery"], 0)
        detail["result"]["verified"] = True
        self.assertEqual(audit.audit_case(case, row, detail)["directCoverageAndVerifiedPassingDelivery"], 1)
        row["passed"] = False
        self.assertEqual(audit.audit_case(case, row, detail)["directCoverageAndVerifiedPassingDelivery"], 0)
        self.assertEqual(audit.audit_case(*sample())["directToolCoverage"], 0)

    def test_resume_needs_all_receipts(self):
        case, row, detail = sample(pauseAfterTool="mail_read", answer="Klar")
        row["resumed"] = True
        checks = detail["result"]["resumeChecks"] = dict.fromkeys(audit.RESUME, True)
        self.assertEqual(audit.audit_case(case, row, detail)["durableResumeAndPassingDelivery"], 1)
        checks["receiptsRetainedExactlyOnce"] = False
        flags = audit.audit_case(case, row, detail)
        self.assertEqual(flags["reportedResume"], 1)
        self.assertEqual(flags["durableResume"], 0)

    def test_reject_stale_stage_and_mixed_run(self):
        for key in ["stage", "row", "fixture"]:
            case, row, detail = sample()
            if key == "stage":
                detail["result"]["stages"][0]["answer"] = "Ældre version"
            elif key == "row":
                detail["row"] = dict(row, passed=False)
            else:
                detail["fixture"]["goal"] = "Ændret opgave"
            with self.assertRaises(ValueError):
                audit.audit_case(case, row, detail)

    def test_partial_run_private_and_never_reported_as_complete(self):
        case, row, detail = sample(missing=True)
        case.key = row["id"]
        second = SimpleNamespace(key="unmeasured")
        report = dict(model=audit.baseline.xxs_stream_eval.MODEL, options=audit.baseline.xxs_stream_eval.OPTIONS,
                      binarySHA256="a"*64, results=[row])
        with TemporaryDirectory() as temp, patch.object(audit, "RUNS", ("sample",)), \
                patch.object(audit.baseline, "suites", return_value={"classic": [case, second]}):
            root = Path(temp)
            folder = root / "sample"
            folder.mkdir()
            (folder / "report.json").write_text(json.dumps(report), encoding="utf-8")
            (folder / "secret-id.json").write_text(json.dumps(detail), encoding="utf-8")
            with self.assertRaises(ValueError):
                audit.audit(root)
            result = audit.audit(root, partial=True)
            self.assertFalse(result["complete"])
            self.assertIsNone(result["checks"])
            self.assertEqual(result["metrics"]["inspected"], 1)
            for value in (case.key, case.fixture["goal"], detail["result"]["answer"]):
                self.assertNotIn(value, json.dumps(result, ensure_ascii=False))


if __name__ == "__main__":
    unittest.main()
