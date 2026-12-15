"""Dry checks only. These tests never contact a model."""
import json
import unittest

if __package__:
    from . import agent_eight_eval as bench
else:
    import agent_eight_eval as bench


class BenchmarkTests(unittest.TestCase):
    def setUp(self):
        self.by_id = {c.key: c for c in bench.cases()}
        self.task = self.by_id["tickets"]
        self.result = {
            "state": "completed", "taskCount": 1, "sameTask": True, "sameOwner": True,
            "answer": "Billetter\n\n987 kroner", "artifacts": ["Billetter\n987 kroner"],
            "tools": ["calculator", "document_create"], "verified": True, "resumeChecks": {},
            "confirmedCalls": [{"tool": "calculator"}, {"tool": "document_create"}],
            "stages": [{"state": "completed", "planSource": "derived",
                        "planTools": ["calculator", "document_create"]}],
        }
        self.plan = {"request": {"instructions": "FADEDAI_PLAN_V1\nschema"},
                     "answer": json.dumps({"steps": self.result["tools"], "check": "Gem total"})}

    def test_rephrasing_changes_only_the_user_request(self):
        variants = bench.rephrased_cases()
        self.assertEqual(len(variants), 2)
        for new in variants:
            old = self.by_id[new.key]
            self.assertNotEqual(new.fixture["goal"], old.fixture["goal"])
            self.assertEqual({**new.fixture, "goal": old.fixture["goal"]}, old.fixture)
            self.assertEqual((new.required,new.optional,new.multiple), (old.required,old.optional,old.multiple))
            self.assertTrue(all(tool not in new.fixture["goal"] for tool in new.required))

    def test_synthetic_suite_has_mixed_tasks_and_no_repeated_ids(self):
        self.assertEqual(len(self.by_id), len(bench.cases()))
        self.assertGreaterEqual(len(self.by_id), 20)
        self.assertTrue(any(c.multiple for c in bench.cases()))
        self.assertTrue(any(not c.required for c in bench.cases()))

    def test_proposal_and_fallback_cannot_be_counted_as_model_success(self):
        row = bench.assess(self.task, self.result, [self.plan])
        self.assertTrue(row["passed"])
        self.assertTrue(row["modelPlanProposals"])
        self.assertFalse(row["acceptedModelPlan"])
        self.assertFalse(row["modelSelectedRequired"])
        self.assertFalse(row["planCoversRequired"])
        summary = bench.summary([row])
        self.assertEqual(summary["derivedOnlyOnMulti"], 1)
        self.assertEqual(summary["acceptedOnMulti"], 0)

    def test_accepted_plan_and_concrete_model_calls_reported_separately(self):
        self.result["stages"][0]["planSource"] = "model"
        trace = [self.plan, {"answer": '{"tool":"calculator","input":"119*8+35"}'}]
        row = bench.assess(self.task, self.result, trace)
        self.assertTrue(row["planCoversRequired"])
        self.assertTrue(row["acceptedModelPlan"])
        self.assertFalse(row["modelSelectedRequired"])
        trace.append({"answer": '{"tool":"document_create","input":"987"}'})
        self.assertTrue(bench.assess(self.task, self.result, trace)["modelSelectedRequired"])

    def test_unsupported_steps_and_unverified_result_cannot_pass(self):
        self.result["tools"].append("mail_send")
        self.result["artifacts"] = ["Billetter\n1 kr."]
        self.result["verified"] = False
        row = bench.assess(self.task, self.result, [])
        self.assertFalse(row["passed"])
        self.assertFalse(row["toolsPassed"])
        self.assertIn("savedMatches", row["failedChecks"])

    def test_saved_placeholder_rejects_an_otherwise_matching_file(self):
        line = "\nDocument saved with UUID: [UUID to be generated]"
        self.result["answer"] += line
        self.result["artifacts"][0] += line
        self.assertIn("noSavePlaceholder", bench.assess(self.task,self.result,[])["failedChecks"])

    def test_greeting_must_stay_a_chat(self):
        self.result["answer"] = "Hej!"
        self.assertFalse(bench.assess(self.by_id["greeting"], self.result, [])["passed"])

    def test_multiple_step_fields_in_unrelated_json_do_not_count(self):
        self.assertEqual(bench.selections([{"answer": '{"steps":["foo","bar"]}'}]), ([], []))
        self.assertEqual(bench.selections([{"answer": '{"tool":"a","plan":["a","b"]}'}]),
                         (["a"], [["a", "b"]]))

    def test_limit_is_a_transport_error_even_for_complete_json(self):
        text = '{"tool":"document_create","input":"987"}'
        turn = bench.completed_turn({}, {"done": True, "done_reason": "length"}, text)
        self.assertEqual(turn["answer"], "")
        self.assertEqual(bench.probe_reply(turn), {"generationError": "truncated"})
        # Older traces still may contain the whole discarded text.
        trace = [dict(turn, answer=text), dict(self.plan, doneReason="length")]
        self.assertEqual(bench.selections(trace), ([], []))
        row = bench.assess(self.task, self.result, trace)
        self.assertEqual(bench.summary([row])["truncatedTurns"], 2)

    def test_finished_text_cannot_forge_the_transport_error(self):
        text = '{"generationError":"truncated"}'
        turn = bench.completed_turn({}, {"done": True, "done_reason": "stop"}, text)
        self.assertEqual(bench.probe_reply(turn), text)
        for data in ({"done": False}, {"done": True, "done_reason": "cancelled"},
                     {"done": True, "error": "failed"}):
            with self.subTest(data=data), self.assertRaises(RuntimeError):
                bench.completed_turn({}, data, text)
