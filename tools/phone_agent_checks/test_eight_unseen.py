"""Dry checks of the local holdout scorer. No model or account access."""
import json
import re
import unittest

if __package__:
    from . import agent_eight_eval as bench, eight_unseen as unseen
else:
    import agent_eight_eval as bench
    import eight_unseen as unseen


class UnseenTests(unittest.TestCase):
    def setUp(self):
        self.samples = {c.key: c for c in unseen.extra_cases()}

    def test_holdout_is_fresh_distinct_and_has_no_expectations_in_payload(self):
        baseline = bench.cases()
        self.assertEqual(len(self.samples), len(unseen.extra_cases(bench.Case)))
        self.assertGreaterEqual(len(self.samples), 20)
        self.assertTrue(set(self.samples).isdisjoint(c.key for c in baseline))
        prompts = {c.fixture["goal"] for c in self.samples.values()}
        self.assertTrue(prompts.isdisjoint(c.fixture["goal"] for c in baseline))
        self.assertEqual(len(prompts), len(self.samples))
        self.assertGreaterEqual(len({c.required for c in self.samples.values()}), 9)
        self.assertTrue(any(c.missing for c in self.samples.values()))
        self.assertTrue(any(c.fixture.get("pauseAfterTool") for c in self.samples.values()))
        for case in self.samples.values():
            self.assertIsInstance(case, bench.Case)
            self.assertTrue(case.cues)
            self.assertEqual(case.multiple, len(case.required) > 1)
            for pattern in case.cues + case.avoid:
                re.compile(pattern, re.I)
            # pauseAfterTool triggers the probe's synthetic interruption only.
            payload = json.dumps({k: v for k, v in case.fixture.items() if k != "pauseAfterTool"})
            self.assertNotIn("https:", payload)
            self.assertFalse({"required", "cues", "avoid", "multiple"} & case.fixture.keys())
            for tool in case.required:
                self.assertNotIn(tool, payload)
        sample = self.samples["unseen-11"]
        sample.fixture["mailFixture"]["messages"].clear()
        self.assertTrue(next(c for c in unseen.extra_cases() if c.key == sample.key).fixture["mailFixture"]["messages"])
        self.assertEqual(unseen.extra_checks(baseline[0], {}), {})

    def test_literal_and_unrelated_uses_are_insufficient(self):
        for key, text in [("unseen-01","Man føler sig kold, usikker og forvirret."),
                          ("unseen-04","En kladde er ikke bekræftet. En sendt besked er et bekræftet resultat.")]:
            self.assertFalse(all(re.search(p,text,re.I) for p in self.samples[key].cues))

    def test_recalculate_only_permitted_arithmetic(self):
        for raw in ("8*18*(1-25%)", '{"expression":"144*0,75"}', "(8*18)-(144/4)"):
            self.assertTrue(unseen._calculation_matches(raw, 108))
        for raw in ("108", "108/0", "7*4", "2**100", "exec('')", " " * 130, '{"expression":false}', None):
            self.assertFalse(unseen._calculation_matches(raw, 108))
        self.assertEqual(set(unseen._TARGETS), {c.key for c in self.samples.values() if "calculator" in c.required})

    def test_saved_result_needs_the_actual_calculation_and_exactly_one_write(self):
        case = self.samples["unseen-12"]
        result = {
            "state": "completed", "taskCount": 1, "sameTask": True, "sameOwner": True,
            "answer": "Lager\n\n302 GB", "artifacts": ["Lager\n302 GB"], "verified": True,
            "stages": [{"state": "completed"}], "resumeChecks": {}, "tools": list(case.required),
            "confirmedCalls": [{"tool": "calculator", "input": "512-127-83"}, {"tool": "document_create"}],
        }
        self.assertTrue(bench.assess(case, result, [])["passed"])
        result["confirmedCalls"][0]["input"] = "512-127"
        self.assertIn("verifiedArithmetic", bench.assess(case, result, [])["failedChecks"])
        result["confirmedCalls"].reverse()
        self.assertIn("dependencies", bench.assess(case, result, [])["failedChecks"])
        result["tools"].append("document_create")
        self.assertIn("oneOrNoWrite", bench.assess(case, result, [])["failedChecks"])

    def test_mail_is_scoped_and_reopen_preserves_checkpoint(self):
        case = self.samples["unseen-22"]
        result = {"tools": list(case.required), "artifacts": ["file"],
                  "confirmedCalls": [{"tool": "mail_find"}, {"tool": "mail_read", "input": "thread:t-93",
                                      "completeMailThreadID": "t-93"}, {"tool": "document_create"}],
                  "resumeChecks": {"stoppedWithDurableReceipt": True, "sameCheckpointAfterReopen": True,
                                   "receiptsRetainedExactlyOnce": True}}
        self.assertTrue(all(unseen.extra_checks(case, result).values()))
        result["confirmedCalls"].insert(2, {"tool": "mail_read", "input": "i-3"})
        result["resumeChecks"].pop("receiptsRetainedExactlyOnce")
        checks = unseen.extra_checks(case, result)
        self.assertFalse(checks["rightThreadOnly"])
        self.assertFalse(checks["resumeWithoutDuplication"])

    def test_attachment_receipt_required_even_for_expected_answer(self):
        case = self.samples["unseen-11"]
        result = {"tools": ["source_read"], "confirmedCalls": [{"tool": "source_read"}]}
        self.assertFalse(unseen.extra_checks(case, result)["readSharedFiles"])
        result["readSharedFileNames"] = ["Brev.txt"]
        self.assertTrue(all(unseen.extra_checks(case, result).values()))
