import contextlib
import io
import json
import os
from pathlib import Path
import plistlib
import re
import signal
import subprocess
import sys
import tempfile
import time
import unittest
from unittest.mock import patch
from xml.etree import ElementTree

from check_asset_compiler import CATALOG_FILES, ICON_FILES, asset_command, exclude_app_catalog, install_app_catalog
from run_xcode import available_budget, cpu_seconds, main, process_snapshot, run, stalled
from xcode_cache import cache_key, restore, snapshot, tracked_inputs


class DeviceAssetPackagingTests(unittest.TestCase):
    def setUp(self):
        scratch = tempfile.TemporaryDirectory()
        self.addCleanup(scratch.cleanup)
        self.root = Path(scratch.name)
        self.catalog = self.root / "compiled"
        self.catalog.mkdir()
        for name, signature in CATALOG_FILES.items():
            (self.catalog / name).write_bytes(signature + b"fixture")
        self.icons = {key: {"CFBundlePrimaryIcon": {"CFBundleIconFiles": files, "CFBundleIconName": "AppIcon"}}
                      for key, files in ICON_FILES.items()}
        (self.catalog / "partial.plist").write_bytes(plistlib.dumps(dict(self.icons, UnrelatedKey="ignore")))

    def test_asset_catalog_does_not_send_filtered_svg_to_coreimage(self):
        catalog = Path(__file__).resolve().parents[1] / "App/Assets.xcassets"
        image_sets = sorted(catalog.rglob("*.imageset/Contents.json"))
        self.assertTrue(image_sets)
        for manifest in image_sets:
            for entry in json.loads(manifest.read_bytes())["images"]:
                filename = entry.get("filename")
                if not filename:
                    continue
                artwork = manifest.with_name(filename)
                with self.subTest(asset=artwork.relative_to(catalog)):
                    self.assertTrue(artwork.is_file())
                    if artwork.suffix.lower() == ".svg":
                        # The Intel simulator has hung in CoreSVG's filter renderer.
                        svg = ElementTree.parse(artwork)
                        self.assertIsNone(svg.find(".//{*}filter"), "Use a transparent PNG for filtered artwork")

    def test_device_project_omits_only_the_app_asset_catalog(self):
        checked_in = Path(__file__).resolve().parents[1] / "SweatCaster.xcodeproj/project.pbxproj"
        baseline = checked_in.read_bytes()
        scratch_project = self.root / "project.pbxproj"
        scratch_project.write_bytes(baseline)
        exclude_app_catalog(scratch_project, self.catalog)
        self.assertEqual(scratch_project.read_bytes(), baseline.replace(b"00000000000000000000002B, ", b"", 1))

    def test_packaging_uses_the_compiled_catalog_and_preserves_existing_bundle_metadata(self):
        app = self.root / "FadedAI.app"
        app.mkdir()
        bundle_info = {"CFBundleIdentifier": "dk.sweatcaster.ios", "CFBundleVersion": "123", "Keep": ["yes"]}
        (app / "Info.plist").write_bytes(plistlib.dumps(bundle_info, fmt=plistlib.FMT_BINARY))
        install_app_catalog(app, self.catalog)
        result = (app / "Info.plist").read_bytes()
        self.assertTrue(result.startswith(b"bplist"))
        self.assertEqual(plistlib.loads(result), dict(bundle_info, **self.icons))
        for name in CATALOG_FILES:
            self.assertEqual((app / name).read_bytes(), (self.catalog / name).read_bytes())

    def test_corrupt_catalog_aborts_before_modifying_the_project(self):
        project = self.root / "project.pbxproj"
        project.write_bytes(b"untouched")
        (self.catalog / "Assets.car").write_bytes(b"invalid")
        with self.assertRaisesRegex(ValueError, "Invalid precompiled asset"):
            exclude_app_catalog(project, self.catalog)
        self.assertEqual(project.read_bytes(), b"untouched")


class BuildProcessTests(unittest.TestCase):
    def execute(self, script, **kwargs):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            defaults = dict(timeout=4, quiet_seconds=3, interval=0.02, poll=0.01,
                            snapshot=lambda pid: ("ps unavailable", {}, False),
                            collect=lambda *args: None)
            defaults.update(kwargs)
            with contextlib.redirect_stdout(io.StringIO()), patch.dict(os.environ, {"GITHUB_STEP_SUMMARY": ""}):
                code = run([sys.executable, "-u", "-c", script], root / "build.log", root / "health", **defaults)
            status = json.loads((root / "health/status.json").read_text())
            return code, status, (root / "build.log").read_text()

    def test_command_error_is_preserved_instead_of_reporting_success(self):
        code, status, log = self.execute("print('compiler error', flush=True); raise SystemExit(17)")
        self.assertEqual(code, 17)
        self.assertEqual(status["reason"], "command_failed")
        self.assertIn("compiler error", log)

    def test_idle_child_is_stopped_and_diagnosed(self):
        idle = lambda pid: ("idle compiler", {pid: {"cpu": 0, "rss_kib": 1024, "name": "compiler"}}, True)
        code, status, _ = self.execute("import time; time.sleep(30)", snapshot=idle,
                                       quiet_seconds=0.25, cpu_idle_seconds=0.1)
        self.assertEqual(code, 124)
        self.assertEqual(status["reason"], "no_output_and_no_cpu_progress")

    def test_quiet_but_cpu_active_child_is_allowed_to_finish(self):
        def active(pid):
            return "active compiler", {pid: {"cpu": time.monotonic(), "rss_kib": 1024, "name": "compiler"}}, True
        code, status, _ = self.execute("import time; time.sleep(0.5)", snapshot=active,
                                       quiet_seconds=0.1, cpu_idle_seconds=0.08)
        self.assertEqual(code, 0)
        self.assertEqual(status["reason"], "completed")

    def test_missing_process_metrics_do_not_falsely_abort(self):
        code, _, _ = self.execute("import time; time.sleep(0.35)", quiet_seconds=0.1, cpu_idle_seconds=0.08)
        self.assertEqual(code, 0)

    def test_total_deadline_still_bounds_an_active_or_unknown_process(self):
        code, status, _ = self.execute("import time; time.sleep(30)", timeout=0.2)
        self.assertEqual(code, 124)
        self.assertEqual(status["reason"], "time_budget_exhausted")

    def test_collection_error_does_not_replace_deadline_exit_or_status(self):
        def unavailable(*args):
            raise OSError("Diagnostics destination unavailable")

        code, status, _ = self.execute("import time; time.sleep(30)", timeout=0.2, collect=unavailable)
        self.assertEqual(code, 124)
        self.assertEqual(status["reason"], "time_budget_exhausted")

    def test_wrapper_records_exhausted_job_budget_without_launch(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            log = root / "build.log"
            diagnostics = root / "health"
            argv = ["run_xcode.py", "--log", str(log), "--diagnostics", str(diagnostics),
                    "--", sys.executable, "-c", "raise SystemExit(17)"]
            env = {"FADEDAI_JOB_STARTED": "1", "GITHUB_STEP_SUMMARY": ""}
            with contextlib.redirect_stdout(io.StringIO()), patch.dict(os.environ, env), patch("sys.argv", argv):
                self.assertEqual(main(), 124)
            self.assertFalse(log.exists())
            status = json.loads((diagnostics / "status.json").read_text())
            self.assertEqual(status["reason"], "time_budget_exhausted")

    def test_cpu_and_deadline_units(self):
        self.assertEqual(cpu_seconds("03:12.50"), 192.5)
        self.assertEqual(cpu_seconds("01:03:12"), 3792)
        self.assertEqual(cpu_seconds("2-01:03:12"), 176592)
        self.assertEqual(available_budget(9000, 1000, 1000 + 220*60), 300)
        self.assertEqual(available_budget(9000, 1000, 1000 + 226*60), 0)
        self.assertEqual(available_budget(9000, 0, 12345), 9000)
        self.assertFalse(stalled(1800, 0, 1750))
        self.assertFalse(stalled(1800, 1700, 0))
        self.assertTrue(stalled(1800, 0, 0))

    def test_build_133_cold_setup_leaves_full_compile_and_cache_budgets(self):
        # Replay the failure: 85 min of preparation used to leave only 140 min,
        # and stopping at minute 225 also made the cache-save condition false.
        started = 1000
        budget = available_budget(210 * 60, started, started + 85 * 60,
                                  job_minutes=330, reserve_minutes=30)
        self.assertEqual(budget, 210 * 60)
        self.assertEqual(available_budget(210 * 60, started, started + 290 * 60,
                                         job_minutes=330, reserve_minutes=30), 10 * 60)
        self.assertEqual(available_budget(210 * 60, started, started + 301 * 60,
                                         job_minutes=330, reserve_minutes=30), 0)
        # Even a budget-limited compile leaves cleanup + health upload (6 min),
        # the 10 min cache upload and final diagnostics inside the job limit.
        self.assertLess(330 - 30 + 6, 330 - 15)
        self.assertLess(330 - 30 + 6 + 10 + 5, 330)

    def test_build_155_cold_fastwan_has_time_for_both_slices(self):
        workflow = (Path(__file__).resolve().parents[1] / ".github/workflows/build.yml").read_text(encoding="utf-8")
        # On the slow Intel runner the first slice took 55 min and the second
        # was at 158/224 when the old 90 min step limit terminated clang.
        steps = workflow.split("      - name: Prepare pinned native FastWan runtime\n")[1:]
        self.assertEqual(len(steps), 2)
        for step in steps:
            preparation = step.split("      - name:", 1)[0]
            self.assertIn("run: python3 tools/prepare_fastwan_native.py", preparation)
            self.assertGreaterEqual(int(re.search(r"timeout-minutes: (\d+)", preparation)[1]), 2 * 55 + 10)

    def test_workflow_and_wrapper_share_the_simulator_budget(self):
        workflow = (Path(__file__).resolve().parents[1] / ".github/workflows/build.yml").read_text(encoding="utf-8")
        test_job = workflow.split("\n  test:\n", 1)[1].split("\n  build:\n", 1)[0]
        job_limit = int(re.search(r"^    timeout-minutes: (\d+)$", test_job, re.M)[1])
        declared_limit = int(re.search(r"FADEDAI_JOB_LIMIT_MINUTES: '(\d+)'", test_job)[1])
        reserve = int(re.search(r"FADEDAI_JOB_RESERVE_MINUTES: '(\d+)'", test_job)[1])
        self.assertEqual(job_limit, declared_limit)
        self.assertGreaterEqual(reserve, 30)
        self.assertIn("(FADEDAI_JOB_LIMIT_MINUTES - 15) * 60", test_job)
        self.assertNotIn("< 225 * 60", test_job)
        compile_step = test_job.split("      - name: Run XCTest on an iPhone simulator\n", 1)[1].split("      - name:", 1)[0]
        step_limit = int(re.search(r"timeout-minutes: (\d+)", compile_step)[1])
        command_limit = int(re.search(r"--minutes (\d+) --", compile_step)[1])
        self.assertGreaterEqual(step_limit - command_limit, 5)
        # The wrapper deducts elapsed setup time before invoking xcodebuild.
        self.assertEqual(command_limit, job_limit - reserve)
        self.assertLessEqual(step_limit, job_limit)
        started = 1000
        for elapsed in (0, 15, 85, 115, 325, 355):
            budget = available_budget(command_limit * 60, started, started + elapsed * 60,
                                      job_minutes=job_limit, reserve_minutes=reserve)
            self.assertEqual(budget, max(0, job_limit - reserve - elapsed) * 60)

    def test_main_passes_explicit_job_budget_and_rejects_invalid_values_before_launch(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            argv = ["run_xcode.py", "--log", str(root / "build.log"), "--diagnostics", str(root / "health"),
                    "--minutes", "210", "--", "fake-xcodebuild"]
            env = {"FADEDAI_JOB_STARTED": "1000", "FADEDAI_JOB_LIMIT_MINUTES": "330",
                   "FADEDAI_JOB_RESERVE_MINUTES": "30"}
            with patch.dict(os.environ, env), patch("sys.argv", argv), patch("run_xcode.time.time", return_value=6100), \
                    patch("run_xcode.run", return_value=0) as execute, contextlib.redirect_stdout(io.StringIO()):
                self.assertEqual(main(), 0)
                self.assertEqual(execute.call_args.kwargs["timeout"], 210 * 60)
            for name, value in (("FADEDAI_JOB_LIMIT_MINUTES", "nan"), ("FADEDAI_JOB_LIMIT_MINUTES", "0"),
                                ("FADEDAI_JOB_RESERVE_MINUTES", "330"), ("FADEDAI_JOB_RESERVE_MINUTES", "-1")):
                with patch.dict(os.environ, dict(env, **{name: value})), patch("sys.argv", argv), \
                        patch("run_xcode.run") as execute, contextlib.redirect_stderr(io.StringIO()):
                    with self.assertRaises(SystemExit) as error:
                        main()
                    self.assertEqual(error.exception.code, 2)
                    execute.assert_not_called()

    def test_snapshot_includes_detached_services_and_their_children_without_arguments(self):
        raw = (" 501 1 00:01.25 42000 /usr/bin/xcodebuild\n"
               " 502 501 02:10.00 64000 /usr/bin/swift-frontend\n"
               " 503 1 01:02.30 4096 /usr/libexec/AssetCatalogSimulatorAgent\n"
               " 504 1 00:10.00 9000 /usr/bin/unrelated\n"
               " 505 1 00:15.00 9000 /Xcode/Support/XCBBuildService\n"
               " 506 505 00:20.00 9000 /usr/bin/swift-frontend\n"
               " 507 504 00:30.00 9000 /usr/bin/unrelated-child\n")
        with patch("run_xcode.command_output", return_value=raw) as diagnostic:
            _, rows, valid = process_snapshot(501)
        self.assertTrue(valid)
        self.assertEqual(set(rows), {501, 502, 503, 505, 506})
        self.assertEqual(rows[502]["cpu"], 130)
        self.assertEqual(diagnostic.call_args.args[0], ["ps", "-axo", "pid=,ppid=,time=,rss=,comm="])

    @unittest.skipUnless(os.name == "posix", "Mac/Linux process groups")
    def test_real_process_snapshot_finds_current_process(self):
        _, rows, valid = process_snapshot(os.getpid())
        self.assertTrue(valid)
        self.assertIn(os.getpid(), rows)

    @unittest.skipUnless(os.name == "posix", "Mac/Linux cancellation semantics")
    def test_cancellation_stops_child_without_retry(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            marker = root / "activity"
            grandchild = "import pathlib,time; p=pathlib.Path('activity'); " \
                         "\nwhile True: p.write_text(str(time.time())); time.sleep(0.03)"
            child = "import subprocess,sys,time; subprocess.Popen([sys.executable, '-c', " \
                    + repr(grandchild) + "]); time.sleep(30)"
            command = [sys.executable, str(Path(__file__).with_name("run_xcode.py")),
                       "--log", str(root / "build.log"), "--diagnostics", str(root / "health"),
                       "--", sys.executable, "-u", "-c", child]
            process = subprocess.Popen(command, cwd=root, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE,
                                       env=dict(os.environ, GITHUB_STEP_SUMMARY="", FADEDAI_JOB_STARTED="0"))
            try:
                deadline = time.monotonic() + 5
                while not marker.exists() and time.monotonic() < deadline:
                    time.sleep(0.02)
                self.assertTrue(marker.exists(), "build child did not start")
                process.send_signal(signal.SIGTERM)
                _, error = process.communicate(timeout=10)
                self.assertEqual(process.returncode, 130, error.decode())
                stamp = marker.read_text()
                time.sleep(0.15)
                self.assertEqual(marker.read_text(), stamp, "child survived cancellation")
                self.assertEqual(json.loads((root / "health/status.json").read_text())["reason"], "cancelled")
            finally:
                if process.poll() is None:
                    process.kill()
                    process.communicate(timeout=5)


class CompiledCacheTests(unittest.TestCase):
    def test_restore_changes_only_identical_tracked_files(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / "App").mkdir()
            paths = [Path("App/Stable.swift"), Path("App/Changed.swift")]
            for path in paths:
                (root / path).write_text("old content")
                os.utime(root / path, ns=(1000000000, 1000000000))
            manifest = root / "cache/inputs.json"
            snapshot(root, manifest, paths)
            # A fresh checkout refreshes timestamps even for unchanged sources.
            for path in paths:
                os.utime(root / path, ns=(2000000000, 2000000000))
            (root / paths[1]).write_text("new content")
            changed_time = (root / paths[1]).stat().st_mtime_ns
            data = json.loads(manifest.read_text())
            data["files"]["../outside"] = data["files"][paths[0].as_posix()]
            manifest.write_text(json.dumps(data))
            self.assertEqual(restore(root, manifest, paths), 1)
            self.assertEqual((root / paths[0]).stat().st_mtime_ns, 1000000000)
            self.assertEqual((root / paths[1]).stat().st_mtime_ns, changed_time)

    def test_restore_ignores_invalid_manifest_shape_and_timestamps(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            relative = Path("BroadcastExtension/SampleHandler.swift")
            source = root / relative
            source.parent.mkdir()
            source.write_text("unchanged")
            manifest = root / "cache/inputs.json"
            snapshot(root, manifest, [relative])
            document = json.loads(manifest.read_text())
            stable_time = source.stat().st_mtime_ns
            for corrupted in ("[]", "{", "null"):
                manifest.write_text(corrupted)
                self.assertEqual(restore(root, manifest, [relative]), 0)
            for mtime in (True, 2 ** 128):
                document["files"][relative.as_posix()]["mtime_ns"] = mtime
                manifest.write_text(json.dumps(document))
                self.assertEqual(restore(root, manifest, [relative]), 0)
                self.assertEqual(source.stat().st_mtime_ns, stable_time)

    def test_incompatible_graph_toolchain_platform_or_native_code_cannot_share_cache(self):
        # Isolate this throwaway repository from the host's injected Git config.
        with tempfile.TemporaryDirectory() as directory, patch.dict(os.environ, {"GIT_CONFIG_COUNT": "0"}):
            root = Path(directory)
            subprocess.run(["git", "init", "-q", str(root)], check=True)
            (root / "Dependencies/Engine").mkdir(parents=True)
            native = root / "Dependencies/Engine/source.c"
            native.write_text("original")
            (root / "App").mkdir()
            app = root / "App/Chat.swift"
            app.write_text("first")
            for extension in ("ShareExtension", "BroadcastExtension"):
                (root / extension).mkdir()
                (root / extension / "Info.plist").write_text("first")
            subprocess.run(["git", "add", "."], cwd=root, check=True)
            packages = root / "packages"
            packages.mkdir()
            state = packages / "workspace-state.json"
            state.write_text('{"dependencies": ["revision-A"]}')
            env = {"ImageVersion": "one", "RUNNER_ARCH": "X64"}
            def key(platform="iphoneos", toolchain="Xcode 26.3"):
                return cache_key(root, packages, platform, env, toolchain)
            original = key()
            self.assertNotEqual(original, key(platform="iphonesimulator"))
            self.assertNotEqual(original, key(toolchain="Xcode 26.4"))
            app.write_text("changed UI")
            self.assertEqual(original, key(), "UI edit should reuse dependency compilation")
            state.write_text('{"dependencies": ["revision-B"]}')
            self.assertNotEqual(original, key())
            state.write_text('{"dependencies": ["revision-A"]}')
            native.write_text("changed native code")
            self.assertNotEqual(original, key())
            tracked = set(tracked_inputs(root))
            for path in ("App/Chat.swift", "ShareExtension/Info.plist", "BroadcastExtension/Info.plist"):
                self.assertIn(Path(path), tracked)
            state.unlink()
            with self.assertRaises(FileNotFoundError):
                key()

    def test_asset_probe_exercises_real_catalog_for_each_destination(self):
        for platform in ("iphoneos", "iphonesimulator"):
            command = asset_command(platform, Path("isolated-output"))
            self.assertIn("App/Assets.xcassets", command)
            self.assertEqual(command[command.index("--platform") + 1], platform)
            self.assertEqual(command[command.index("--compile") + 1], "isolated-output")
            self.assertIn("AppIcon", command)


if __name__ == "__main__":
    unittest.main()
