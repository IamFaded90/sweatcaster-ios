"""Verify the fixtures and grading in isolation. No model or app is started."""
import re
import unittest

if __package__:
    from . import xxs_extra as extra, xxs_swarm_report as report
else:
    import xxs_extra as extra
    import xxs_swarm_report as report


def fake_run(cases):
    return dict(model="fixture", stream=True, options={}, binarySHA256="c"*64,
                summary=dict(unexpectedToolCallsOnNoToolTasks=0, resumedPassed=0),
                results=[dict(id=c.key, seconds=2, passed=True) for c in cases])


def fake_save(case, answer):
    return dict(answer=answer, state="completed", taskCount=1, sameTask=True, sameOwner=True,
                stages=[], tools=list(case.required), artifacts=[answer.replace("\n\n", "\n", 1)],
                confirmedCalls=[dict(tool=t, input="972/6") for t in case.required], verified=True)


class Coverage(unittest.TestCase):
    def setUp(self):
        self.classic = [*report.bench.cases(), *report.eight_unseen.extra_cases(report.bench.Case)]
        self.fresh = report.xxs_fresh.cases()
        self.extra = extra.cases()
        self.runs = list(map(fake_run, [self.classic, self.fresh, self.extra]))

    def test_unique_and_isolated(self):
        all_cases = self.classic + self.fresh + self.extra
        self.assertEqual(len(all_cases), 150)
        self.assertEqual(len({case.key for case in all_cases}), 150)
        self.assertEqual(len({case.fixture["goal"].casefold().strip() for case in all_cases}), 150)
        self.assertEqual(sum("pauseAfterTool" in case.fixture for case in self.extra), 11)
        self.assertEqual(sum("correction" in case.fixture for case in self.extra), 6)
        for case in self.extra:
            fixture = case.fixture
            self.assertFalse({"required", "cues", "avoid", "key", "total", "expected"} & fixture.keys())
            for pattern in (*case.cues, *case.avoid):
                re.compile(pattern, re.I)
            if "pauseAfterTool" in fixture:
                self.assertIn(fixture["pauseAfterTool"], case.required[:-1])
            if "mailFixture" in fixture:
                self.assertTrue(all("@example.test" in m["sender"] for m in fixture["mailFixture"]["messages"]))
            self.assertEqual("calculator" in case.required, case.total is not None)

    def test_saved_evidence_must_be_in_body_and_calculation_must_be_real(self):
        case = next(c for c in self.extra if c.total == 162)
        result = fake_save(case, "162 kroner\n\nJeg er færdig.")
        result["resumeChecks"] = dict(stoppedWithDurableReceipt=True, sameCheckpointAfterReopen=True,
                                      receiptsRetainedExactlyOnce=True)
        self.assertIn("documentBodyEvidence", extra.assess(case, result, [])["failedChecks"])
        result.update(fake_save(case, "Fordeling\n\n162 kroner hver"))
        self.assertTrue(extra.assess(case, result, [])["passed"])
        result["confirmedCalls"][0]["input"] = "972/5"
        self.assertIn("verifiedArithmetic", extra.assess(case, result, [])["failedChecks"])

    def test_revision_requires_identical_remaining_text_and_two_saved_versions(self):
        case = next(c for c in self.extra if c.original_time)
        original = "Besked\n\nIda, vi ses til yoga mandag kl. 12.55."
        revised = original.replace("12.55", "13.25")
        result = fake_save(case, revised)
        result.update(firstAnswer=original, firstSavedDocuments=["v1"], revisedSavedDocuments=["v2"], resumeChecks={},
                      revision=1, relation="revise")
        result["artifacts"].append(original.replace("\n\n", "\n", 1))
        result["tools"] *= 2
        self.assertTrue(extra.assess(case, result, [])["passed"])
        result["answer"] += " Husk kaffe."
        self.assertIn("onlyTimeChanged", extra.assess(case, result, [])["failedChecks"])
        result.update(answer=revised, revisedSavedDocuments=["v1"])
        self.assertIn("twoVersions", extra.assess(case, result, [])["failedChecks"])

    def test_aggregate_does_not_hide_failures_or_partial_first_plan(self):
        self.runs[-1]["results"][0].update(passed=False, error="never publish", multi=True,
                                            requiredTools=["source_read", "calculator"], planCoversRequired=True,
                                            modelPlans=[["source_read"], ["source_read", "calculator"]])
        self.runs[-1]["summary"].update(unexpectedToolCallsOnNoToolTasks=2, resumedPassed=1)
        data = report.aggregate(*self.runs)
        self.assertEqual(data["all"], [149, 150])
        self.assertEqual(data["extra"], [56, 57])
        self.assertEqual(data["unexpectedToolTasks"], 2)
        self.assertEqual(data["resumedInStream"], 1)
        self.assertEqual(data["firstPlanCoversRequiredToolTypes"], [0, 1])
        self.assertEqual(data["anyPlanCoversRequiredToolTypes"], [1, 1])
        self.assertNotIn("never publish", str(data))

    def test_aggregate_rejects_mixed_or_partial_runs(self):
        for key, value in (("model", "different"), ("binarySHA256", "d"*64), ("stream", False), ("options", {"n": 1})):
            with self.subTest(key=key), self.assertRaises(ValueError):
                report.aggregate(*self.runs[:2], {**self.runs[2], key: value})
        self.runs[-1]["results"].pop()
        with self.assertRaises(ValueError):
            report.aggregate(*self.runs)
