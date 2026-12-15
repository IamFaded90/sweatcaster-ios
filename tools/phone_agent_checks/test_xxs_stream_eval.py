"""Offline checks for the fresh Danish holdout. No Docker or model required."""
import io
import json
import re
import unittest
from unittest.mock import Mock, patch

if __package__:
    from . import xxs_stream_eval as stream, xxs_fresh as fresh
else:
    import xxs_stream_eval as stream
    import xxs_fresh as fresh


class StreamTests(unittest.TestCase):
    event = {"instructions": "system", "history": [{"role": "assistant", "content": "tidligere"}],
             "prompt": "Hvilken dag?"}

    def call(self, *chunks):
        local = Mock()
        local.open.return_value = io.BytesIO(b"\n".join(
            json.dumps(c, ensure_ascii=False).encode() for c in chunks))
        result = stream.streamed_call(local, self.event)
        request = local.open.call_args.args[0]
        self.assertEqual(request.full_url, "http://127.0.0.1:11434/api/chat")
        payload = json.loads(request.data)
        self.assertIs(payload["stream"], True)
        self.assertIs(payload["think"], False)
        self.assertEqual(payload["model"], "qwen35-faded-iq3xxs:xxs")
        self.assertEqual(payload["options"]["num_ctx"], 3072)
        self.assertEqual(payload["options"]["num_predict"], 512)
        self.assertEqual([m["content"] for m in payload["messages"]], ["system", "tidligere", "Hvilken dag?"])
        return result

    def test_fragmented_danish_and_terminal_content(self):
        turn = self.call({"message": {"thinking": "discard", "content": ""}, "done": False},
                         {"message": {"content": '{"answer":"lør'}, "done": False},
                         {"message": {"content": 'dag"}'}, "done": True, "eval_count": 7})
        self.assertEqual(json.loads(turn["answer"]), {"answer": "lørdag"})
        self.assertEqual(turn["contentChunks"], 2)
        self.assertNotIn("discard", json.dumps(turn))
        self.assertGreaterEqual(turn["durationMs"], turn["firstContentMs"])
        self.assertEqual(turn["evalCount"], 7)

    def test_does_not_accept_truncated_empty_or_error(self):
        for chunk in ({"message": {"content": "partial"}, "done": False},
                      {"message": {"content": ""}, "done": True},
                      {"error": "failed", "done": True},
                      {"message": {"content": 1}, "done": True}):
            with self.subTest(chunk=chunk), self.assertRaises((RuntimeError, ValueError)):
                self.call(chunk)

    def test_no_redirect(self):
        with self.assertRaises(RuntimeError):
            stream.NoRedirect().redirect_request(None)

    def test_limit_without_visible_tokens_still_reports_truncation(self):
        turn = self.call({"done": True, "done_reason": "length"})
        self.assertIsNone(turn["firstContentMs"])
        self.assertEqual(turn["contentChunks"], 0)
        self.assertEqual(stream.bench.probe_reply(turn), {"generationError": "truncated"})

    def test_both_transports_discard_whole_limited_action_before_retry(self):
        case = fresh.cases()[0]
        event = dict(self.event, event="model")
        result = {"event": "result", "state": "completed"}
        fragment = '{"tool":"document_create","input":"Discard this"}'
        for module in (stream, stream.bench):
            process = Mock(stdin=io.StringIO(), stdout=map(json.dumps, [event, event, result]))
            process.wait.return_value = process.poll.return_value = 0
            trace = []
            with self.subTest(module=module.__name__), patch.object(module.subprocess, "Popen") as start, \
                 patch.object(module.urllib.request, "build_opener") as client:
                start.return_value = process
                process.__enter__ = Mock(return_value=process)
                process.__exit__ = Mock(return_value=False)
                client.return_value.open.side_effect = [
                    io.BytesIO(json.dumps(dict(message=dict(content=fragment), done=True,
                                                 done_reason="length")).encode()),
                    io.BytesIO(b'{"message":{"content":"new"},"done":true,"done_reason":"stop"}'),
                ]
                self.assertEqual(module.invoke(case, "fake", trace), result)
                self.assertEqual([json.loads(s) for s in process.stdin.getvalue().splitlines()],
                                 [case.fixture, {"generationError": "truncated"}, "new"])
                self.assertNotIn("Discard this", json.dumps(trace))

    def test_stdio_sends_only_fixture_then_one_reassembled_string_per_turn(self):
        case = fresh.cases()[0]
        event = dict(self.event, event="model")
        result = {"event": "result", "state": "completed"}
        process = Mock(stdin=io.StringIO(), stdout=map(json.dumps, [event, event, result]))
        process.wait.return_value = process.poll.return_value = 0
        trace = []
        with patch.object(stream.subprocess, "Popen") as start, \
             patch.object(stream.urllib.request, "build_opener") as client:
            start.return_value.__enter__.return_value = process
            client.return_value.open.side_effect = [
                io.BytesIO(b'{"message":{"content":"part"}}\n{"message":{"content":" one"},"done":true}'),
                io.BytesIO(b'{"message":{"content":"next"},"done":true}'),
            ]
            self.assertEqual(stream.invoke(case, "fake", trace), result)
            command = start.call_args.args[0]
            self.assertEqual(command[command.index("--network")+1], "none")
            self.assertIn("--pull=never", command)
            self.assertEqual(command[-2:], ["/out/PhoneAgentEval", "real-model"])
        self.assertEqual([json.loads(s) for s in process.stdin.getvalue().splitlines()],
                         [case.fixture, "part one", "next"])
        self.assertEqual([t["contentChunks"] for t in trace], [2, 1])


class CaseTests(unittest.TestCase):
    def setUp(self):
        self.samples = fresh.cases()

    def test_fifty_distinct_from_existing_43(self):
        old = fresh.bench.cases() + fresh.unseen.extra_cases()
        self.assertEqual(len(old), 43)
        self.assertEqual(len(self.samples), 50)
        self.assertEqual(len(set(c.key for c in self.samples)), 50)
        prompts = {c.fixture["goal"] for c in self.samples}
        self.assertEqual(len(prompts), 50)
        self.assertTrue(prompts.isdisjoint(c.fixture["goal"] for c in old))
        self.assertEqual(sum(bool(c.required) for c in self.samples), 40)
        self.assertEqual(sum(c.multiple for c in self.samples), 30)
        self.assertEqual(sum("pauseAfterTool" in c.fixture for c in self.samples), 6)
        self.assertEqual(sum("correction" in c.fixture for c in self.samples), 3)
        for c in self.samples:
            self.assertTrue(c.cues and c.fixture["compactProfile"])
            self.assertEqual("calculator" in c.required, c.total is not None)
            for pattern in c.cues+c.avoid:
                re.compile(pattern, re.I)
            allowed = {"goal", "context", "correction", "compactProfile", "sourceFiles", "mailFixture",
                       "pauseAfterTool", "sharedFileBodies", "hasSharedFile"}
            self.assertFalse(c.fixture.keys() - allowed)
            data = json.dumps({k:v for k,v in c.fixture.items() if k != "pauseAfterTool"})
            for tool in c.required:
                self.assertNotIn(tool, data)

    def result(self, number, text):
        case = self.samples[number-1]
        tools = list(case.required)
        saved = ["Notat\n"+text] if "document_create" in tools else []
        return dict(state="completed", answer="Notat\n\n"+text if saved else text, taskCount=1, sameTask=True,
                    sameOwner=True, verified=True, stages=[dict(state="completed")], artifacts=saved,
                    tools=tools, resumeChecks={}, directCalls=tools.copy(),
                    confirmedCalls=[dict(tool=t, input="0") for t in tools],
                    readSharedFileNames=list(case.fixture.get("sharedFileBodies", {})))

    def test_no_tool_reply_is_not_credit_for_an_unexpected_write(self):
        result = self.result(6, "Pude")
        self.assertTrue(fresh.assess(self.samples[5], result, [])["passed"])
        result["tools"] = ["document_create"]
        result["artifacts"] = ["notat"]
        row = fresh.assess(self.samples[5], result, [])
        self.assertTrue(row["answerPassed"])
        self.assertFalse(row["passed"])
        self.assertIn("noUnexpectedWrite", row["failedChecks"])

    def test_verified_calculation_separate_from_correct_answer_and_tool_selection(self):
        case = self.samples[20]
        result = self.result(21, "280 mærker")
        calc = result["confirmedCalls"][0]
        calc["input"] = "13*24-32"
        row = fresh.assess(case, result, [])
        self.assertTrue(row["passed"])
        self.assertFalse(row["modelSelectedRequired"])
        self.assertTrue(row["directVerified"])
        trace = [{"request": {}, "answer": json.dumps({"tool": t})} for t in case.required]
        self.assertTrue(fresh.assess(case, result, trace)["modelSelectedRequired"])
        for bad in ("280", "13*24", "0/0", "open('test')"):
            calc["input"] = bad
            self.assertIn("verifiedArithmetic", fresh.assess(case, result, trace)["failedChecks"])
        calc["input"] = "13*24-32"
        result["confirmedCalls"].reverse()
        self.assertIn("dependencies", fresh.assess(case, result, trace)["failedChecks"])
        result["artifacts"] *= 2
        self.assertIn("oneOrNoWrite", fresh.assess(case, result, trace)["failedChecks"])

    def test_matching_substring_in_wrong_number_does_not_count(self):
        case = self.samples[10]
        for wrong in ("1167", "1679", "167,03", "-167", "3,167", "−167"):
            self.assertFalse(fresh.assess(case, self.result(11, wrong), [])["answerPassed"])

    def test_resume_and_cited_attachment_must_be_verified(self):
        case = self.samples[28]
        result = self.result(29, "273")
        result["confirmedCalls"][1]["input"] = "420-147"
        result["resumeChecks"] = dict(stoppedWithDurableReceipt=True, sameCheckpointAfterReopen=True,
                                      receiptsRetainedExactlyOnce=True)
        self.assertTrue(fresh.assess(case, result, [])["passed"])
        result["readSharedFileNames"] = []
        result["resumeChecks"]["sameCheckpointAfterReopen"] = False
        failures = fresh.assess(case, result, [])["failedChecks"]
        self.assertIn("readSharedFiles", failures)
        self.assertIn("resumeWithoutDuplication", failures)

    def test_mail_from_wrong_thread_cannot_pass(self):
        case = self.samples[43]
        result = self.result(44, "Mølleengen, JK-47")
        result["confirmedCalls"][1].update(input="thread:t-93", completeMailThreadID="t-93")
        self.assertTrue(fresh.assess(case, result, [])["passed"])
        result["confirmedCalls"][1]["input"] = "thread:t-71"
        self.assertIn("rightThreadOnly", fresh.assess(case, result, [])["failedChecks"])

    def test_revision_requires_identical_body_except_for_time(self):
        case = self.samples[47]
        text = "Mads, vi spiller skak tirsdag kl. 16.40."
        result = self.result(48, text)
        result["tools"].append("document_create")
        result.update(firstAnswer="Notat\n\n"+text.replace("16.40", "15.25"),
                      relation="revise", revision=1, firstSavedDocuments=["a"], revisedSavedDocuments=["b"])
        result["artifacts"].append(result["firstAnswer"].replace("\n\n","\n",1))
        self.assertTrue(fresh.assess(case, result, [])["passed"])
        result["answer"] += " Ny tekst."
        result["revisedSavedDocuments"] = ["a"]
        failed = fresh.assess(case, result, [])["failedChecks"]
        self.assertIn("onlyTimeChanged", failed)
        self.assertIn("twoVersions", failed)
        self.assertIn("savedMatches", failed)


if __name__ == "__main__":
    unittest.main()
