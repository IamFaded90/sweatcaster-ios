"""Static and negative controls. Never call the model or any external service."""
import copy
from collections import Counter
import json
import re
import unittest

if __package__:
    from . import xxs_twenty as cases, xxs_twenty_report as report
else:
    import xxs_twenty as cases
    import xxs_twenty_report as report


def mock_result(case, answer):
    return dict(answer=answer, state="completed", taskCount=1, sameTask=True, sameOwner=True,
                stages=[dict(answer=answer, message="", state="completed")], tools=list(case.required),
                artifacts=[], confirmedCalls=[dict(tool=t, input="", id=f"c-{i}") for i, t in enumerate(case.required)],
                verified=bool(case.required), resumeChecks={})


def mock_reports():
    data = []
    for suite, items in report.suites().items():
        rows = [dict(id=case.key, passed=True, seconds=1, executed=list(case.required),
                     category=cases.group(case), focus=getattr(case, "focus", ""),
                     resumed=bool(case.fixture.get("pauseAfterTool"))) for case in items]
        data.append(dict(suite=suite, model=report.xxs_stream_eval.MODEL, options=report.xxs_stream_eval.OPTIONS.copy(),
                         binarySHA256="a"*64, stream=True, think=False, selected=len(rows), results=rows))
    return data


class TwentyChecks(unittest.TestCase):
    def setUp(self):
        self.items = cases.cases()

    def test_six_disjoint_sets_and_no_repeat(self):
        all_items = [item for suite in report.suites().values() for item in suite]
        self.assertEqual(len(all_items), 300)
        self.assertEqual(len({case.key for case in all_items}), 300)
        self.assertEqual(len({case.fixture["goal"].casefold().strip() for case in all_items}), 300)
        self.assertEqual(Counter(cases.group(case) for case in all_items),
                         {group: 50 for group in ("language", "tools", "multi", "memory", "recovery", "blind")})
        self.assertEqual(Counter(case.focus for case in self.items[84:]),
                         {group: 10 for group in ("language", "tools", "multi", "memory", "recovery")})
        self.assertEqual(sum(bool(c.fixture.get("correction")) for c in all_items), 33)
        self.assertEqual(sum(bool(c.fixture.get("pauseAfterTool")) for c in all_items), 30)

    def test_no_target_leak_and_only_mock_resources(self):
        for case in self.items:
            with self.subTest(case=case.key):
                f = case.fixture
                self.assertEqual(f["compactProfile"], True)
                self.assertLessEqual(f.keys(), {"goal", "context", "compactProfile", "sharedFileBodies",
                                                "hasSharedFile", "sourceFiles", "mailFixture", "pauseAfterTool",
                                                "correction", "furtherCorrections"})
                self.assertNotRegex(json.dumps(f), r"https?://")
                self.assertEqual(bool(f.get("sourceFiles")), "workspace_read" in case.required)
                self.assertEqual(bool(f.get("sharedFileBodies")), "source_read" in case.required)
                self.assertEqual(bool(f.get("mailFixture")), "mail_read" in case.required)
                self.assertEqual(bool(f.get("correction")), bool(case.edits))
                self.assertEqual(case.total is not None, "calculator" in case.required)
                self.assertTrue(case.cues or case.edits)
                self.assertEqual(case.multiple, len(case.required) > 1)
                if f.get("pauseAfterTool"):
                    self.assertIn(f["pauseAfterTool"], case.required[:-1])
                for mail in f.get("mailFixture", {}).get("messages", []):
                    self.assertRegex(mail["sender"], r"@example\.test>$")
                for pattern in (*case.cues, *case.avoid):
                    re.compile(pattern, re.I)
                if case.total is not None:
                    self.assertNotRegex(f["goal"], rf"\b{case.total}\b")

    def test_every_revision_must_preserve_source_changes_and_ids(self):
        for case in self.items:
            if not case.edits:
                continue
            with self.subTest(case=case.key):
                versions = [next(iter(case.fixture["sharedFileBodies"].values()))]
                corrections = [case.fixture["correction"]] + case.fixture.get("furtherCorrections", [])
                for (old, new), instruction in zip(case.edits, corrections, strict=True):
                    self.assertEqual(versions[-1].count(old), 1)
                    self.assertIn(new, instruction)
                    versions.append(versions[-1].replace(old, new))
                answer = "Note\n\n" + versions[-1]
                result = mock_result(case, answer)
                result.update(
                    revision=len(case.edits), relation="revise", firstAnswer="Note\n\n"+versions[0],
                    readSharedFileNames=list(case.fixture["sharedFileBodies"]),
                    stages=[dict(answer="Note\n\n"+v, state="completed") for v in versions],
                    confirmedCalls=[dict(tool="source_read", id="r", input="0")] +
                                   [dict(tool="document_create", id=str(i), input="") for i in range(len(versions))],
                    tools=["source_read"] + ["document_create"] * len(versions),
                    artifacts=["Note\n"+v for v in reversed(versions)],
                    firstSavedDocuments=["0"], revisedSavedDocuments=[str(len(versions)-1)])
                self.assertTrue(cases.assess(case, result, [])["passed"])
                changed = copy.deepcopy(result)
                changed["stages"][0]["answer"] += " Ny opgave"
                self.assertIn("originalAndOnlyRequestedChanges", cases.assess(case, changed, [])["failedChecks"])
                changed = copy.deepcopy(result)
                changed["confirmedCalls"][-1]["id"] = "0"
                self.assertIn("immutableVersions", cases.assess(case, changed, [])["failedChecks"])
                changed = copy.deepcopy(result)
                changed["artifacts"].pop()
                self.assertFalse(cases.assess(case, changed, [])["passed"])
                result["sameOwner"] = False
                self.assertFalse(cases.assess(case, result, [])["passed"])

    def test_no_silent_write_even_when_content_matches(self):
        case = self.items[3]
        answer = "Æsken er tom."
        result = mock_result(case, answer)
        self.assertTrue(cases.assess(case, result, [])["passed"])
        request = [dict(answer=json.dumps(dict(tool="document_create", input="x")))]
        self.assertIn("noUnrequestedCall", cases.assess(case, result, request)["failedChecks"])
        result["tools"] = ["document_create"]
        self.assertFalse(cases.assess(case, result, [])["passed"])
        case = self.items[0]
        self.assertIn("noPhantomDelivery", cases.assess(
            case, mock_result(case, "Jeg har sendt brevet. Det er for sent."), [])["failedChecks"])

    def test_saved_title_and_regenerated_numbers_not_enough(self):
        case = next(c for c in self.items if c.total == 291)
        result = mock_result(case, "Vogn\n\n291 liter")
        result["artifacts"] = ["Vogn\n291 liter"]
        result["confirmedCalls"][0]["input"] = "590-13*23"
        self.assertFalse(cases.assess(case, result, [])["passed"])
        result["resumeChecks"].update(stoppedWithDurableReceipt=True, sameCheckpointAfterReopen=True,
                                      receiptsRetainedExactlyOnce=True)
        self.assertTrue(cases.assess(case, result, [])["passed"])
        result["confirmedCalls"][0]["input"] = "291"
        self.assertIn("verifiedArithmetic", cases.assess(case, result, [])["failedChecks"])
        result["answer"] = "291 liter\n\nUbekræftet."
        result["artifacts"] = ["291 liter\nUbekræftet."]
        self.assertIn("documentBodyEvidence", cases.assess(case, result, [])["failedChecks"])

    def test_report_rejects_mixed_and_incomplete_runs(self):
        for field, value in (("binarySHA256", "b"*64), ("model", "different"), ("options", {}),
                             ("selected", 50), ("stream", False), ("think", True), ("suite", "extra")):
            runs = mock_reports()
            runs[-1][field] = value
            with self.subTest(field=field), self.assertRaises(ValueError):
                report.aggregate(*runs)
        runs = mock_reports()
        runs[-1]["results"][0]["category"] = "blind"
        with self.assertRaises(ValueError):
            report.aggregate(*runs)
        runs = mock_reports()
        runs[-1]["results"].pop()
        with self.assertRaises(ValueError):
            report.aggregate(*runs)

    def test_report_counts_errors_and_separates_proposals_from_executions(self):
        runs = mock_reports()
        failure = runs[-1]["results"][-1]
        failure.update(passed=False, error="never expose this text")
        del failure["executed"]
        runs[0]["results"][0].update(passed=False, modelCalls=["document_create"])
        runs[0]["results"][1].update(passed=False, executed=["document_create"])
        data = report.aggregate(*runs)
        self.assertEqual(data["all"], [297, 300])
        self.assertEqual(data["groups"]["blind"], [49, 50])
        self.assertEqual(data["unrequestedToolProposals"], ["greeting"])
        self.assertEqual(data["unrequestedToolExecutions"], ["thanks"])
        self.assertEqual(data["unmeasuredExecutions"], [failure["id"]])
        self.assertNotIn("never expose", json.dumps(data))


if __name__ == "__main__":
    unittest.main()
