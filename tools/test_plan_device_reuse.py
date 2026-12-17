import copy
import itertools
import os
from pathlib import Path
import re
import subprocess
import tempfile
import unittest
from unittest.mock import patch

from plan_device_reuse import ARTIFACT, BRANCH, DIGEST, RUN, SOURCE, device_recipe, eligible, ensure_source


class DeviceReuseTests(unittest.TestCase):
    def setUp(self):
        self.run = {"id": RUN, "head_branch": BRANCH, "head_sha": SOURCE, "event": "push", "status": "completed",
                    "conclusion": "failure", "path": ".github/workflows/build.yml"}
        self.jobs = [{"name": "build", "id": 154341809409, "conclusion": "success"}, {"name": "test", "conclusion": "failure"}]
        self.artifacts = [{"id": ARTIFACT, "name": "FadedAI-device-candidate", "expired": False,
                           "digest": DIGEST, "workflow_run": {"head_sha": SOURCE}}]

    def test_device_success_can_be_reused_after_ci_only_test_repair(self):
        self.assertTrue(eligible([".github/workflows/build.yml", "tools/check_fastwan_install.py"],
                                 self.run, self.jobs, self.artifacts))

    def test_shallow_followup_fetches_only_the_original_verified_commit(self):
        with patch("plan_device_reuse.subprocess.run") as command:
            command.return_value.returncode = 1
            ensure_source()
            self.assertEqual(command.call_args.args[0],
                             ["git", "fetch", "--no-tags", "--depth=1", "origin", SOURCE])
            self.assertTrue(command.call_args.kwargs["check"])
            self.assertEqual(command.call_args.kwargs["timeout"], 60)
        with patch("plan_device_reuse.subprocess.run") as command:
            command.return_value.returncode = 0
            ensure_source()
            self.assertEqual(command.call_count, 1, "Do not fetch when the source is already available")
        with patch("plan_device_reuse.subprocess.run", side_effect=[
                subprocess.CompletedProcess([], 1), subprocess.CalledProcessError(1, "git")]):
            with self.assertRaises(subprocess.CalledProcessError):
                ensure_source()

    def test_pinned_source_can_be_recovered_from_a_real_shallow_checkout(self):
        with tempfile.TemporaryDirectory() as directory, patch.dict(os.environ, {"GIT_CONFIG_COUNT": "0"}):
            root = Path(directory)
            upstream, checkout = root / "upstream", root / "checkout"
            def git(*args, cwd=None):
                result = subprocess.run(["git", *args], cwd=cwd, capture_output=True, text=True, timeout=20)
                self.assertEqual(result.returncode, 0, result.stderr)
                return result.stdout.strip()
            git("init", "-q", str(upstream))
            commits = []
            for number in range(3):
                (upstream / "fixture").write_text(str(number))
                git("add", "fixture", cwd=upstream)
                git("-c", "user.name=CI Test", "-c", "user.email=ci@example.invalid",
                    "commit", "-qm", "fixture", cwd=upstream)
                commits.append(git("rev-parse", "HEAD", cwd=upstream))
            git("clone", "--no-local", "--depth=2", str(upstream), str(checkout))
            self.assertEqual(len(git("rev-list", "HEAD", cwd=checkout).splitlines()), 2)
            original_run = subprocess.run
            def in_checkout(*args, **kwargs):
                return original_run(*args, cwd=checkout, **kwargs)
            with patch("plan_device_reuse.SOURCE", commits[0]), \
                    patch("plan_device_reuse.subprocess.run", side_effect=in_checkout):
                ensure_source()
            self.assertEqual(git("rev-parse", "HEAD", cwd=checkout), commits[2])
            self.assertEqual(git("diff", "--name-only", commits[0], "HEAD", cwd=checkout), "fixture")

    def test_only_arcade_transport_may_change(self):
        from plan_device_reuse import arcade_recipe
        source = (Path(__file__).parent / "prepare_arcade.py").read_text(encoding="utf-8")
        identity = arcade_recipe(source)
        self.assertEqual(identity, arcade_recipe(source.replace("pnggroup", "mirror")))
        for key in ("REVISION =", "CORES =", "def patch_compatibility(", "--recursive"):
            self.assertNotEqual(identity, arcade_recipe(source.replace(key, "changed")))

    def test_mismatched_arcade_input_keeps_device_build_enabled(self):
        import plan_device_reuse as planner
        workflow = (Path(__file__).resolve().parents[1] / ".github/workflows/build.yml").read_text()
        with tempfile.TemporaryDirectory() as temp:
            output = Path(temp) / "outputs"
            with patch.dict(os.environ, {"GITHUB_REF_NAME": BRANCH, "GITHUB_EVENT_NAME": "push",
                                         "GITHUB_OUTPUT": str(output)}), patch.object(
                    planner, "ensure_source"), patch.object(planner, "same_arcade_inputs", return_value=False), \
                    patch.object(planner.subprocess, "check_output",
                                 side_effect=["tools/prepare_arcade.py", workflow]), patch.object(planner, "api") as api:
                planner.main()
                api.assert_not_called()
            self.assertEqual(output.read_text().strip(), "reuse=false")

    def test_device_toolchain_flags_and_packaging_are_part_of_reuse_identity(self):
        workflow = (Path(__file__).resolve().parents[1] / ".github/workflows/build.yml").read_text()
        identity = device_recipe(workflow)
        self.assertEqual(identity, device_recipe(workflow.replace("SWIFT_OPTIMIZATION_LEVEL=-Onone", "")))
        for original, replacement in (("CODE_SIGNING_REQUIRED=NO", "CODE_SIGNING_REQUIRED=YES"),
                                      ("Xcode_26.3.app", "Xcode_26.4.app"),
                                      ("App/FadedAI.entitlements", "App/Other.entitlements")):
            self.assertNotEqual(identity, device_recipe(workflow.replace(original, replacement)))

    def test_every_app_dependency_packaging_or_unknown_change_requires_compilation(self):
        for path in ("App/PhoneAgenda.swift", "Dependencies/Engine/Package.swift", "Tests/Agenda.swift",
                     "tools/package_memory_request.py", "tools/resolve_packages.py", "backend/server.py"):
            with self.subTest(path=path):
                self.assertFalse(eligible([path], self.run, self.jobs, self.artifacts))

    def test_failed_or_wrong_source_build_is_never_reused(self):
        for change in ({"id": RUN + 1}, {"head_branch": "other"}, {"conclusion": "cancelled"}, {"head_sha": "0" * 40}, {"status": "in_progress"},
                       {"path": "another.yml"}, {"event": "pull_request"}):
            self.assertFalse(eligible([], dict(self.run, **change), self.jobs, self.artifacts))
        self.assertFalse(eligible([], self.run, [{"name": "build", "conclusion": "failure"}], self.artifacts))

        self.assertFalse(eligible([], self.run, [dict(self.jobs[0], id=9999)], self.artifacts))

    def test_workflow_downloads_only_the_verified_pair_from_the_pinned_run(self):
        workflow = (Path(__file__).resolve().parents[1] / ".github/workflows/build.yml").read_text()
        plan = workflow.split("\n  device-plan:\n", 1)[1].split("\n  test:\n", 1)[0]
        self.assertIn(BRANCH, plan)
        self.assertIn("b3ec0848170bf217081f4a64eef964e82a061f5c", plan)
        reuse = workflow.split("\n  reuse-device:\n", 1)[1].split("\n  repackage_102:\n", 1)[0]
        self.assertIn(f"actions/artifacts/{ARTIFACT}/zip", reuse)
        self.assertIn(DIGEST.split(":")[1], reuse)
        self.assertIn("verify_ipa.py ready/FadedAI-unsigned.ipa", reuse)
        self.assertIn("verify_ipa.py ready/FadedAI-AltStore-memory-request.ipa", reuse)
        self.assertIn("--require-memory-request", reuse)

    def test_missing_expired_or_replaced_artifact_requires_compilation(self):
        self.assertFalse(eligible([], self.run, self.jobs, []))
        for change in ({"id": ARTIFACT + 1}, {"expired": True}, {"digest": "sha256:wrong"},
                       {"workflow_run": {"head_sha": "0" * 40}}):
            artifact = dict(copy.deepcopy(self.artifacts[0]), **change)
            self.assertFalse(eligible([], self.run, self.jobs, [artifact]))

    def test_reuse_never_bypasses_the_actual_workflow_test_gate(self):
        workflow = (Path(__file__).resolve().parents[1] / ".github/workflows/build.yml").read_text()
        publish = workflow.split("\n  publish:\n", 1)[1]
        expression = re.search(r"^    if: \$\{\{ (.+) \}\}$", publish, re.M)[1]
        for build, reuse, test in itertools.product(("success", "failure", "cancelled", "skipped"), repeat=3):
            condition = expression.replace("always()", "True").replace("&&", "and").replace("||", "or")
            for name, result in {"build": build, "reuse-device": reuse, "test": test, "repackage_102": "skipped"}.items():
                condition = condition.replace(f"needs.{name}.result", repr(result))
            condition = condition.replace("github.ref_name", repr(BRANCH))
            # Evaluate only the repository's fixed boolean gate, with no builtins or external inputs.
            actual = eval(condition, {"__builtins__": {}}, {})
            expected = test == "success" and (build == "success" or reuse == "success")
            with self.subTest(build=build, reuse=reuse, test=test):
                self.assertEqual(actual, expected)


if __name__ == "__main__":
    unittest.main()
