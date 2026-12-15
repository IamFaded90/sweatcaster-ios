import unittest

if __package__:
    from . import xxs_swarm_report as report
else:
    import xxs_swarm_report as report


class Coverage(unittest.TestCase):
    def setUp(self):
        def fake(cases):
            return dict(model="test", stream=True, options={}, binarySHA256="a"*64,
                        summary=dict(unexpectedToolCallsOnNoToolTasks=0, resumedPassed=0),
                        results=[dict(id=c.key, seconds=2, passed=True) for c in cases])
        self.a = fake([*report.bench.cases(), *report.eight_unseen.extra_cases(report.bench.Case)])
        self.b = fake(report.xxs_fresh.cases())

    def test_denominator_includes_failures_and_does_not_export_text(self):
        self.b["results"][0].update(passed=False, error="never publish this")
        data = report.aggregate(self.a, self.b)
        self.assertEqual(data["all"], [92, 93])
        self.assertNotIn("never publish", str(data))
        self.assertEqual(len(data["errors"]), 1)

    def test_targeted_or_duplicate_results_cannot_replace_the_full_set(self):
        self.a["results"][0] = self.a["results"][1]
        with self.assertRaises(ValueError):
            report.aggregate(self.a, self.b)
        self.a["results"].pop()
        with self.assertRaises(ValueError):
            report.aggregate(self.a, self.b)

    def test_first_plan_with_unrelated_action_is_not_credited(self):
        case = next(c for c in report.bench.cases() if c.required)
        row = next(r for r in self.a["results"] if r["id"] == case.key)
        row.update(multi=True, modelPlans=[[*case.required, "unrelated_write"]])
        self.assertEqual(report.aggregate(self.a, self.b)["firstPlanCoversRequiredToolTypes"], [0, 1])
        row.update(modelPlans=[[*case.required, "tool_help"]])
        self.assertEqual(report.aggregate(self.a, self.b)["firstPlanCoversRequiredToolTypes"], [1, 1])

    def test_rejects_mismatched_runtime(self):
        self.b.update(binarySHA256="b"*64)
        with self.assertRaises(ValueError):
            report.aggregate(self.a, self.b)
