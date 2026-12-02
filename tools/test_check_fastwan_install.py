"""Exercise simulator lifecycle failures without requiring Apple's SDK."""
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch

import check_fastwan_install as probe


class SimulatorProbeTests(unittest.TestCase):
    device = {"udid": "test-simulator", "state": "Shutdown"}
    app = Path("NativeInstallProbe.app")

    def test_prewarm_does_not_require_a_compiled_framework_or_wait_for_migration(self):
        with patch.object(probe.platform, "system", return_value="Darwin"), \
             patch.object(probe, "simulator", return_value=self.device), \
             patch.object(probe, "validate_xcframework") as validate, \
             patch.object(probe, "run") as run:
            probe.main(["--boot-only"])
        validate.assert_not_called()
        run.assert_called_once_with(["xcrun", "simctl", "boot", "test-simulator"])

    def test_first_boot_can_finish_after_build118s_three_minute_deadline(self):
        commands = []

        def simctl(command, timeout=90, **kwargs):
            commands.append(command[2])
            if command[2] == "bootstatus" and timeout <= 241:
                raise subprocess.TimeoutExpired(command, timeout)
            return probe.MARKER if command[2] == "launch" else ""

        with patch.object(probe, "run", side_effect=simctl), patch.object(probe.subprocess, "run") as cleanup:
            probe.install_and_load(self.device, self.app)
        self.assertEqual(commands, ["boot", "bootstatus", "install", "launch"])
        self.assertEqual(cleanup.call_args.args[0], ["xcrun", "simctl", "uninstall", "test-simulator", probe.IDENTIFIER])

    def test_booted_and_booting_still_require_readiness_without_restart(self):
        for state in ("Booted", "Booting"):
            with self.subTest(state=state), patch.object(probe, "run", return_value=probe.MARKER) as run, \
                 patch.object(probe.subprocess, "run"):
                probe.install_and_load(dict(self.device, state=state), self.app)
                self.assertEqual([call.args[0][2] for call in run.call_args_list], ["bootstatus", "install", "launch"])

    def test_readiness_timeout_never_installs_or_launches_and_is_reported_as_startup(self):
        error = subprocess.TimeoutExpired("bootstatus", probe.BOOT_TIMEOUT)
        with patch.object(probe, "run", side_effect=error) as run, patch.object(probe.subprocess, "run") as cleanup:
            with self.assertRaisesRegex(RuntimeError, "startup.*native installation has not run"):
                probe.install_and_load(dict(self.device, state="Booted"), self.app)
        self.assertEqual([call.args[0][2] for call in run.call_args_list], ["bootstatus"])
        cleanup.assert_not_called()

    def test_real_boot_failure_is_not_retried_or_ignored(self):
        error = subprocess.CalledProcessError(1, "bootstatus")
        with patch.object(probe, "run", side_effect=error) as run, patch.object(probe.subprocess, "run") as cleanup:
            with self.assertRaises(subprocess.CalledProcessError):
                probe.install_and_load(dict(self.device, state="Booted"), self.app)
        run.assert_called_once()
        cleanup.assert_not_called()

    def test_rejected_install_does_not_launch_and_preserves_error(self):
        error = subprocess.CalledProcessError(35, "install")
        with patch.object(probe, "run", side_effect=["", error]) as run, patch.object(probe.subprocess, "run") as cleanup:
            with self.assertRaises(subprocess.CalledProcessError) as raised:
                probe.install_and_load(dict(self.device, state="Booted"), self.app)
        self.assertIs(raised.exception, error)
        self.assertEqual([call.args[0][2] for call in run.call_args_list], ["bootstatus", "install"])
        cleanup.assert_called_once()

    def test_launch_without_native_success_marker_still_fails(self):
        with patch.object(probe, "run", return_value="") as run, patch.object(probe.subprocess, "run") as cleanup:
            with self.assertRaisesRegex(RuntimeError, "did not confirm"):
                probe.install_and_load(dict(self.device, state="Booted"), self.app)
        self.assertEqual([call.args[0][2] for call in run.call_args_list], ["bootstatus", "install", "launch"])
        cleanup.assert_called_once()

    def test_uninstall_timeout_keeps_successful_framework_load(self):
        timeout = subprocess.TimeoutExpired("uninstall", 30)
        with patch.object(probe, "run", side_effect=["", "", probe.MARKER]) as run, \
             patch.object(probe.subprocess, "run", side_effect=timeout), patch("builtins.print") as report:
            probe.install_and_load(dict(self.device, state="Booted"), self.app)
        self.assertEqual([call.args[0][2] for call in run.call_args_list], ["bootstatus", "install", "launch"])
        self.assertIn("Timed out uninstalling", report.call_args.args[0])

    def test_uninstall_timeout_preserves_failed_launch(self):
        failure = subprocess.CalledProcessError(3, "launch")
        timeout = subprocess.TimeoutExpired("uninstall", 30)
        with patch.object(probe, "run", side_effect=["", "", failure]), \
             patch.object(probe.subprocess, "run", side_effect=timeout), patch("builtins.print"):
            with self.assertRaises(subprocess.CalledProcessError) as raised:
                probe.install_and_load(dict(self.device, state="Booted"), self.app)
        self.assertIs(raised.exception, failure)

    def test_probe_allows_cold_compilers_beyond_build121s_timeout(self):
        compile_commands = []

        def commands(command, timeout=90, **kwargs):
            if command[0] == "swiftc" or command[:4] == ["xcrun", "--sdk", "iphonesimulator", "clang"]:
                if timeout <= 120:
                    raise subprocess.TimeoutExpired(command, timeout)
                compile_commands.append((command, timeout))
            return "/mock/iphonesimulator.sdk"

        with TemporaryDirectory() as temporary:
            root = Path(temporary)
            source = root / "FastWanNative.framework"
            source.mkdir()
            with patch.object(probe, "ROOT", root), \
                 patch.object(probe.platform, "system", return_value="Darwin"), \
                 patch.object(probe, "simulator", return_value=self.device), \
                 patch.object(probe, "validate_xcframework"), \
                 patch.object(probe, "select", return_value=source), \
                 patch.object(probe, "run", side_effect=commands), \
                 patch.object(probe, "install_and_load") as install:
                probe.main([])
        self.assertEqual(len(compile_commands), 2)
        self.assertTrue(all(timeout == probe.COMPILE_TIMEOUT for _, timeout in compile_commands))
        install.assert_called_once()


if __name__ == "__main__":
    unittest.main()
