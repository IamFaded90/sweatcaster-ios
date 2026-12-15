"""Offline checks for the XXS25 harness. No Ollama, Docker, real data or network."""
from collections import Counter
import copy
import dataclasses
import json
from pathlib import Path
import tempfile
from types import SimpleNamespace
import unittest
from unittest.mock import patch

if __package__:
    from . import xxs25_eval as runner
else:
    import xxs25_eval as runner


def result(answer, *, state="completed", tools=(), shared=(), docs=()):
    return dict(answer=answer, message="", state=state, sameTask=True, sameOwner=True,
                taskCount=1, artifacts=list(docs), stages=[dict(answer=answer, message="", state=state)],
                tools=list(tools), directCalls=list(tools), readSharedFileNames=list(shared), verified=True,
                confirmedCalls=[dict(tool=t, id=str(i), input="") for i, t in enumerate(tools)],
                resumeChecks={})


class SuiteTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.groups = dict(runner.groups(runner.GROUPS))
        cls.tasks = [(group, s, c) for group, batch in cls.groups.items() for s, c in batch]

    def test_inventory(self):
        self.assertEqual(list(map(len, self.groups.values())), [300, 200, 150, 100, 100, 100])
        self.assertEqual(len({c.fixture["goal"] for _, _, c in self.tasks}), 950)
        self.assertEqual(len({c.key for _, _, c in self.tasks}), 950)
        self.assertEqual(Counter(len(c.edits) for _, c in self.groups["long"]), {4: 40, 5: 30, 6: 30})
        self.assertTrue(all(len(c.required) >= 2 for _, c in self.groups["tools"]))
        sample = runner.pilot(self.tasks)
        self.assertEqual(sum(runner.protected(s, c) for _, s, c in sample), 0)
        self.assertEqual(sum(runner.protected(s, c) for _, s, c in self.tasks), 66)
        self.assertEqual(sum(bool(c.required) for _, _, c in sample), 14)
        self.assertEqual(runner.digest([(g, s, dataclasses.asdict(c)) for g, s, c in sample]),
                         "317a84c78a98c131df259e473a56e10e8bbb2129c64a08511b66fb32115feeb0")

    def test_no_empty_pass_or_unplanned_action(self):
        for g, _, case in self.tasks:
            if g != "classic":
                self.assertFalse(runner.content(case, [""]))
                self.assertFalse(runner.content(case, ["Godt klaret!"]))
        case = self.groups["everyday"][0][1]
        answer = "Bente fejede ofte."
        self.assertTrue(runner.evidence("new", case, result(answer), [])["passed"])
        self.assertFalse(runner.evidence("new", case, result(answer, tools=["calculator"]), [])["passed"])
        self.assertFalse(runner.evidence("new", case, result(answer), [dict(answer='{"tool":"mail_find"}')])["passed"])

    def test_clarification_must_be_pending(self):
        case = self.groups["missing"][0][1]
        question = "Hvor mange havde du før?"
        self.assertTrue(runner.evidence("new", case, result(question, state="needsHelp"), [])["passed"])
        self.assertFalse(runner.evidence("new", case, result(question), [])["passed"])
        self.assertFalse(runner.evidence("new", case, result("Kan du svare?", state="needsHelp"), [])["passed"])

    def test_correct_number_needs_verified_calculation(self):
        case = self.groups["tools"][0][1]
        correct = result("92", tools=case.required, shared=case.fixture["sharedFileBodies"])
        correct["confirmedCalls"][-1]["input"] = "129-42+5"
        self.assertTrue(runner.evidence("new", case, correct, [])["passed"])
        wrong = copy.deepcopy(correct)
        wrong["confirmedCalls"][-1]["input"] = "92"
        self.assertFalse(runner.evidence("new", case, wrong, [])["passed"])
        correct["verified"] = False
        self.assertFalse(runner.evidence("new", case, correct, [])["passed"])

    def test_reopen_requires_all_checks_and_single_delivery(self):
        case = self.groups["recovery"][0][1]
        good = result("Kode\n\nK52V", tools=case.required, shared=case.fixture["sharedFileBodies"], docs=["Kode\nK52V"])
        good["resumeChecks"] = dict(stoppedWithDurableReceipt=True, sameCheckpointAfterReopen=True,
                                    receiptsRetainedExactlyOnce=True)
        self.assertTrue(runner.evidence("new", case, good, [])["resumedPassed"])
        for check in good["resumeChecks"]:
            bad = copy.deepcopy(good)
            bad["resumeChecks"][check] = False
            self.assertFalse(runner.evidence("new", case, bad, [])["passed"])
        good["tools"].append("document_create")
        self.assertFalse(runner.evidence("new", case, good, [])["passed"])

    def test_every_intermediate_version(self):
        for _, case in self.groups["long"]:
            versions = [next(iter(case.fixture["sharedFileBodies"].values()))]
            for old, new in case.edits:
                self.assertEqual(versions[-1].count(old), 1)
                versions.append(versions[-1].replace(old, new))
            self.assertTrue(runner.content(case, versions))
            versions[1] += " Uvedkommende."
            self.assertFalse(runner.content(case, versions))

    def test_direct_sources_and_history(self):
        mail = self.groups["tools"][12][1]
        prompt = runner.raw_input(mail.fixture)[0]
        self.assertTrue(all(msg["body"] in prompt for msg in mail.fixture["mailFixture"]["messages"]))
        case = self.groups["long"][0][1]
        trace = []
        with patch.object(runner.stream, "streamed_call", return_value={"answer": "Svar"}) as call:
            runner.raw(None, case.fixture, trace)
            self.assertEqual(call.call_count, 5)
            self.assertEqual(call.call_args.kwargs["plain_options"], runner.OPTIONS)
            self.assertEqual(runner.OPTIONS["temperature"], 0.2)
            self.assertEqual(runner.stream.OPTIONS["temperature"], 0.7)
            self.assertIsNot(runner.OPTIONS, runner.stream.OPTIONS)
            self.assertEqual(len(call.call_args.args[1]["history"]), 8)

    def test_partial_resume_and_mismatch(self):
        args = SimpleNamespace(mode="raw", tag="unit", details=False, resume=False)
        selected = self.tasks[:2]
        runner.BASE.mkdir(parents=True, exist_ok=True)
        with tempfile.TemporaryDirectory(dir=runner.BASE) as tmp, patch.object(runner, "BASE", Path(tmp)), \
                patch.object(runner.stream, "streamed_call", side_effect=[RuntimeError(), dict(answer="Tak", doneReason="stop")]) as call:
            self.assertEqual(runner.execute(args, selected), 1)
            args.resume = True
            with self.assertRaises(ValueError):
                runner.execute(args, selected[::-1])
            self.assertEqual(runner.execute(args, selected), 1)
            report = json.loads((Path(tmp)/"unit"/"report.json").read_bytes())
            self.assertTrue(report["complete"])
            self.assertEqual(report["summary"]["measured"], 2)
            self.assertEqual(report["summary"]["errors"], 1)
            self.assertEqual(call.call_count, 2)


if __name__ == "__main__":
    unittest.main()
