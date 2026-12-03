from pathlib import Path
import signal
import unittest
from unittest.mock import patch

from stop_xcode_workers import owned_workers, quiesce


class WorkerCleanupTests(unittest.TestCase):
    root = Path("/Users/runner/work/_temp/SweatCasterTests")

    def test_only_compilers_with_this_exact_build_directory_are_owned(self):
        raw = '''101 /Xcode/swift-frontend -emit-module-path /Users/runner/work/_temp/SweatCasterTests/Build/a
102 /Xcode/clang -fmodule-map-file=/Users/runner/work/_temp/SweatCasterTests/Build/map
103 /Xcode/swift-frontend /Users/runner/work/_temp/SweatCasterTests-other/Build/a
104 /usr/bin/python /Users/runner/work/_temp/SweatCasterTests/worker.py
105 /Xcode/SWBBuildService
106 /Xcode/swift-frontend /Users/runner/work/_temp/OtherBuild/a
107 /Xcode/xcodebuild -derivedDataPath /Users/runner/work/_temp/SweatCasterTests
invalid line
'''
        self.assertEqual(owned_workers(raw, self.root.as_posix()), {101, 102, 107})

    def test_quoted_directory_and_invalid_broad_directory(self):
        self.assertEqual(owned_workers('123 /Xcode/swiftc -o "/tmp/a build/DerivedData/object"',
                                       "/tmp/a build/DerivedData"), {123})
        with self.assertRaises(ValueError):
            owned_workers("123 /Xcode/swiftc -o /tmp/object", "/tmp")

    def test_quiet_cache_needs_no_signals(self):
        calls = []
        self.assertEqual(quiesce(self.root.as_posix(), listing=lambda: "", kill=lambda *args: calls.append(args)), 0)
        self.assertEqual(calls, [])

    def test_detached_worker_is_stopped_and_disappearance_is_verified(self):
        raw = "123 /Xcode/swift-frontend -o " + self.root.as_posix() + "/object"
        state = [raw]
        signals = []
        def terminate(pid, sig):
            signals.append((pid, sig))
            state[0] = ""
        # SIGKILL does not exist on Windows; the tested policy still runs there.
        with patch.object(signal, "SIGKILL", 9, create=True):
            self.assertEqual(quiesce(self.root.as_posix(), listing=lambda: state[0], kill=terminate), 1)
        self.assertEqual(signals, [(123, signal.SIGTERM)])

    def test_resistant_worker_blocks_cache_save(self):
        raw = "123 /Xcode/swift-frontend -o " + self.root.as_posix() + "/object"
        signals = []
        with patch.object(signal, "SIGKILL", 9, create=True):
            with self.assertRaisesRegex(RuntimeError, "must not be saved"):
                quiesce(self.root.as_posix(), listing=lambda: raw, kill=lambda *args: signals.append(args),
                        grace=0, force_grace=0)
        self.assertEqual(signals, [(123, signal.SIGTERM), (123, 9)])


if __name__ == "__main__":
    unittest.main()
