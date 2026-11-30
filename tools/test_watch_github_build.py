import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch
import watch_github_build as watch


class BuildWatchTests(unittest.TestCase):
    def state(self, conclusion=None):
        run = dict(id=42, run_number=123, head_sha="a"*40, status="completed" if conclusion else "in_progress",
                   conclusion=conclusion, html_url="https://github.com/owner/repo/actions/runs/42")
        return watch.summarize("owner/repo", run, [], [
            dict(id=1, name="FadedAI-device-candidate", expired=False),
            dict(id=2, name="FadedAI-AltStore-memory-request", expired=False)])

    def test_only_success_offers_final_memory_package(self):
        self.assertEqual(self.state()["downloads"], [])
        self.assertEqual(self.state("failure")["downloads"], [])
        self.assertEqual([x["name"] for x in self.state("success")["downloads"]], ["FadedAI-AltStore-memory-request"])

    def test_failure_notification_is_once_even_after_restart(self):
        with tempfile.TemporaryDirectory() as directory, patch.object(watch.subprocess, "run") as run:
            run.return_value.returncode = 0
            run.return_value.stdout = "queued"
            run.return_value.stderr = ""
            folder = Path(directory)
            watch.notify("thread", "codex", folder, self.state("failure"))
            watch.notify("thread", "codex", folder, self.state("failure"))
            self.assertEqual(run.call_count, 1)
            self.assertNotIn("--resume", run.call_args.args[0])
            self.assertEqual(json.loads((folder / "notified.json").read_text())["state"], "queued")

    def test_active_failure_and_escaped_status(self):
        state = self.state()
        state["failures"] = [{"name": "test", "conclusion": "failure"}]
        self.assertEqual(watch.event(state), "failure")
        self.assertIsNone(watch.event(self.state()))
        with tempfile.TemporaryDirectory() as directory:
            state["error"] = "<script>bad</script>"
            watch.save(Path(directory), state)
            self.assertNotIn("<script>", (Path(directory) / "status.html").read_text(encoding="utf-8"))
            self.assertEqual(json.loads((Path(directory) / "status.json").read_text(encoding="utf-8"))["sha"], "a"*40)

    def test_monitor_expiry_is_not_a_build_failure(self):
        state = dict(status="monitor_timeout", sha="a"*40)
        self.assertEqual(watch.event(state), "monitor_stopped")
        with tempfile.TemporaryDirectory() as directory, patch.object(watch.subprocess, "run") as run:
            run.return_value.returncode = 0
            run.return_value.stdout = "queued"
            run.return_value.stderr = ""
            watch.notify("thread", "codex", Path(directory), state)
            self.assertIn("monitor_stopped", run.call_args.args[0][-1])

    def test_cancelled_run_with_failed_test_is_not_an_automatic_retry(self):
        state = self.state("cancelled")
        state["failures"] = [{"name": "test", "conclusion": "failure"}]
        self.assertEqual(watch.event(state), "stopped")


if __name__ == "__main__":
    unittest.main()
