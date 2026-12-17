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

    def test_build_161_slow_install_gets_five_minutes_without_restart(self):
        def simulate(cmd, timeout=90, **kwargs):
            if cmd[2] == "install":
                self.assertEqual(timeout, 300)
                if timeout <= 90:
                    raise subprocess.TimeoutExpired(cmd, timeout)
            return probe.MARKER if cmd[2] == "launch" else ""

        with patch.object(probe, "run", side_effect=simulate) as run, patch.object(probe.subprocess, "run"):
            probe.install_and_load(dict(self.device, state="Booted"), self.app)
        self.assertEqual([c.args[0][2] for c in run.call_args_list], ["bootstatus", "install", "launch"])

    def test_build_161_recovers_only_the_target_and_requires_fresh_proof(self):
        timeout = subprocess.TimeoutExpired("install", 300)
        for response in (probe.MARKER, ""):
            with self.subTest(response=response), patch.object(
                    probe, "run", side_effect=["", timeout, "", "", "", response]) as run, patch.object(
                    probe.subprocess, "run") as cleanup:
                if response:
                    probe.install_and_load(dict(self.device, state="Booted"), self.app)
                else:
                    with self.assertRaisesRegex(RuntimeError, "did not confirm"):
                        probe.install_and_load(dict(self.device, state="Booted"), self.app)
                calls = run.call_args_list
                self.assertEqual([c.args[0][2] for c in calls],
                                 ["bootstatus", "install", "shutdown", "bootstatus", "install", "launch"])
                self.assertEqual(calls[2].args[0], ["xcrun", "simctl", "shutdown", "test-simulator"])
                self.assertEqual(calls[3].args[0], ["xcrun", "simctl", "bootstatus", "test-simulator", "-b"])
                self.assertEqual(calls[1], calls[4])
                cleanup.assert_called_once()

    def test_failed_recovery_is_bounded_and_never_launches(self):
        timeout = subprocess.TimeoutExpired("install", 300)
        for recovery in ([timeout], ["", timeout], ["", "", timeout]):
            with self.subTest(recovery=recovery), patch.object(
                    probe, "run", side_effect=["", timeout, *recovery]) as run, patch.object(
                    probe.subprocess, "run") as cleanup:
                with self.assertRaises((subprocess.TimeoutExpired, RuntimeError)):
                    probe.install_and_load(dict(self.device, state="Booted"), self.app)
                commands = [c.args[0][2] for c in run.call_args_list]
                self.assertEqual(commands.count("shutdown"), 1)
                self.assertNotIn("launch", commands)
                cleanup.assert_called_once()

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

    def test_build_157_pid_only_uses_this_launch_receipt_before_cleanup(self):
        with TemporaryDirectory() as root:
            folder = Path(root) / "tmp"
            folder.mkdir()
            commands = []
            def simctl(command, **kwargs):
                commands.append(command[2])
                if command[2] == "launch":
                    self.assertEqual(command[-2], probe.IDENTIFIER)
                    self.assertRegex(command[-1], r"^[a-f0-9]{32}$")
                    (folder / f"fastwan-{command[-1]}.txt").write_text(probe.MARKER, encoding="utf-8")
                    return "dk.fadedai.native-install-probe: 20762"
                if command[2] == "get_app_container":
                    self.assertEqual(command[3:], ["test-simulator", probe.IDENTIFIER, "data"])
                    return root
                return ""
            with patch.object(probe, "run", side_effect=simctl), patch.object(probe.subprocess, "run") as cleanup:
                probe.install_and_load(dict(self.device, state="Booted"), self.app)
            self.assertEqual(commands, ["bootstatus", "install", "launch", "get_app_container"])
            cleanup.assert_called_once()

    def test_stale_success_and_pid_alone_cannot_pass_even_after_retry(self):
        with TemporaryDirectory() as root:
            folder = Path(root) / "tmp"
            folder.mkdir()
            (folder / "fastwan-old.txt").write_text(probe.MARKER)
            pid = probe.IDENTIFIER + ": 20762"
            with patch.object(probe, "run", side_effect=[pid, root, pid, root]) as run, \
                 patch.object(probe, "RECEIPT_TIMEOUT", 0), \
                 self.assertRaisesRegex(RuntimeError, "did not confirm"):
                probe.verify_launch("test-simulator")
            self.assertEqual(run.call_count, 4)
            self.assertNotEqual(run.call_args_list[0].args[0][-1], run.call_args_list[2].args[0][-1])

    def test_missing_handshake_can_recover_on_second_launch(self):
        with TemporaryDirectory() as root, patch.object(probe, "RECEIPT_TIMEOUT", 0), \
             patch.object(probe, "run", side_effect=[probe.IDENTIFIER + ": 1", root, probe.MARKER]) as run:
            probe.verify_launch("test-simulator")
        self.assertEqual([call.args[0][2] for call in run.call_args_list], ["launch", "get_app_container", "launch"])

    def test_receipt_can_arrive_after_console_detaches(self):
        with TemporaryDirectory() as root:
            folder = Path(root) / "tmp"
            folder.mkdir()
            def deliver(_):
                (folder / "fastwan-delayed.txt").write_text(probe.MARKER)
            with patch.object(probe, "run", return_value=root), patch.object(probe.time, "sleep", side_effect=deliver):
                self.assertTrue(probe.read_receipt("test-simulator", "delayed"))

    def test_loader_error_or_damaged_receipt_never_retries(self):
        for result in ("Native framework entry points are missing", "bad " + probe.MARKER, ""):
            with self.subTest(result=result), TemporaryDirectory() as root:
                folder = Path(root) / "tmp"
                folder.mkdir()
                (folder / "fastwan-test.txt").write_text(result)
                with patch.object(probe.secrets, "token_hex", return_value="test"), \
                     patch.object(probe, "run", side_effect=[probe.IDENTIFIER + ": 2", root]) as run, \
                     self.assertRaisesRegex(RuntimeError, "probe reported"):
                    probe.verify_launch("test-simulator")
                self.assertEqual(run.call_count, 2)

    def test_launch_errors_are_not_retried_or_masked_by_receipt(self):
        error = subprocess.CalledProcessError(3, "launch")
        with patch.object(probe, "run", side_effect=error) as run, \
             self.assertRaises(subprocess.CalledProcessError) as raised:
            probe.verify_launch("test-simulator")
        self.assertIs(raised.exception, error)
        run.assert_called_once()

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
