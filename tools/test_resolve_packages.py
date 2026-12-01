import contextlib
import io
import os
from pathlib import Path
import sys
import tempfile
import time
import unittest

from resolve_packages import attempt


class PackageResolutionTests(unittest.TestCase):
    def run_child(self, script, **kwargs):
        log = io.StringIO()
        with contextlib.redirect_stdout(io.StringIO()):
            result = attempt([sys.executable, '-u', '-c', script], log, **kwargs)
        return result, log.getvalue()

    def test_completed_output_and_exit_code_are_preserved(self):
        code, log = self.run_child("print('Resolved package graph')", timeout=10, idle=5)
        self.assertEqual(code, 0)
        self.assertIn('Resolved package graph', log)

    def test_failed_resolve_is_not_reported_as_success(self):
        code, log = self.run_child("print('Failed fetching dependency'); raise SystemExit(7)", timeout=10, idle=5)
        self.assertEqual(code, 7)
        self.assertIn('Failed fetching', log)

    def test_silent_stalled_process_is_terminated(self):
        code, log = self.run_child('import time; time.sleep(20)', timeout=10, idle=0.4)
        self.assertEqual(code, 124)
        self.assertIn('no progress output', log)

    def test_chatty_process_still_has_total_deadline(self):
        code, log = self.run_child('import time\nwhile True: print("fetching", flush=True); time.sleep(.05)', timeout=0.6, idle=5)
        self.assertEqual(code, 124)
        self.assertIn('total time limit', log)

    @unittest.skipUnless(os.name == 'posix', 'Xcode uses POSIX process groups')
    def test_timeout_also_stops_child_helpers(self):
        with tempfile.TemporaryDirectory() as folder:
            marker = Path(folder) / 'helper-still-running'
            child = f'import time; from pathlib import Path; time.sleep(1.5); Path({str(marker)!r}).touch()'
            parent = f'import subprocess, sys, time; subprocess.Popen([sys.executable, "-c", {child!r}]); print("helper started", flush=True); time.sleep(20)'
            code, _ = self.run_child(parent, timeout=10, idle=0.4)
            self.assertEqual(code, 124)
            time.sleep(1.6)
            self.assertFalse(marker.exists(), 'A detached Git helper survived the timeout')


if __name__ == '__main__':
    unittest.main()
