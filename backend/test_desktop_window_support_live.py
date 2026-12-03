"""Opt-in end-to-end Windows check with a disposable window owned by the test."""

import os
from pathlib import Path
import subprocess
from time import monotonic, sleep
from uuid import uuid4

import pytest

from sweatcaster.desktop_companion import DesktopCompanion


@pytest.mark.skipif(os.name != "nt" or os.getenv("FADEDAI_TEST_WINDOW_SUPPORT") != "1",
                    reason="opens a disposable Windows Forms checkbox")
def test_guide_and_takeover_with_real_windows_automation(tmp_path):
    title = "Arian Windows-test " + uuid4().hex
    script = """
param([string]$FixtureCaption)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms
$form = New-Object Windows.Forms.Form
$form.Text = $FixtureCaption
$form.Size = New-Object Drawing.Size(290,130)
$form.ShowInTaskbar = $false
$box = New-Object Windows.Forms.CheckBox
$box.Text = 'Testmarkering'
$box.AutoSize = $true
$box.Location = New-Object Drawing.Point(18,18)
$form.Controls.Add($box)
$box.add_CheckedChanged({ if ($box.Checked) { $form.Text = 'Trin kontrolleret' } })
$form.ShowDialog() | Out-Null
"""
    fixture = "& {" + script + "} '" + title + "'"
    powershell = Path(os.environ["SystemRoot"]) / "System32/WindowsPowerShell/v1.0/powershell.exe"
    process = subprocess.Popen([str(powershell), "-NoProfile", "-WindowStyle", "Hidden", "-Command", fixture],
                               creationflags=subprocess.CREATE_NO_WINDOW, stderr=subprocess.PIPE)
    companion = DesktopCompanion(tmp_path, None)

    def wait_for(check):
        deadline = monotonic() + 22
        while monotonic() < deadline:
            if process.poll() is not None:
                pytest.fail(process.stderr.read().decode(errors="replace") or "Testvinduet lukkede.")
            if result := check():
                return result
            sleep(.12)
        titles = [window.title for window in companion.windows.list_windows() if window.pid == process.pid]
        pytest.fail(str((companion.status()["support"], titles)))

    try:
        found = wait_for(lambda: next((w for w in companion.action({"action": "windows"})["windows"]
                                       if w["title"] == title), None))
        target = companion.action({"action": "select", "window": found["id"]})["target"]["id"]
        companion.action({"action": "support", "target": target, "command": "start", "goal": "Klik på Testmarkering"})
        wait_for(lambda: companion.status()["support"]["phase"] == "step")
        companion.discuss({"message": "Tag over herfra", "companionTarget": target})
        wait_for(lambda: companion.status()["support"]["phase"] == "done")
        observed = companion.windows.task_window(companion.target[1])
        assert observed.pid == process.pid and observed.title == "Trin kontrolleret"
    finally:
        companion.close()
        if process.poll() is None:
            process.terminate()
        process.wait(timeout=10)
        process.stderr.close()
