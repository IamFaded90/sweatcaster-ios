import os
import subprocess
import sys
import time

import pytest

from sweatcaster.desktop_performance import BALANCED, PERFORMANCE, PerformanceCheck, WindowPriority
from sweatcaster.desktop_runtime import DesktopError


class Plans:
    scheme = BALANCED

    def offer(self):
        return {"previous": BALANCED, "target": PERFORMANCE, "label": "Høj ydeevne"}

    def current(self):
        return self.scheme

    def activate(self, scheme):
        self.scheme = scheme


def poll(check, condition):
    for _ in range(150):
        row = check.view()
        if condition(row):
            return row
        time.sleep(0.02)
    raise AssertionError(check.view())


def test_before_after_and_restore(tmp_path):
    plans = Plans()
    check = PerformanceCheck(tmp_path, lambda: [{"state": "working", "kind": "chat"}],
                             sample=lambda: {"cpu": 22.0 if plans.scheme == BALANCED else 61}, plans=plans, count=2, pause=.01)
    key = check.action({"action":"start", "symptom":"Brave hænger"})["id"]
    before = poll(check, lambda d: d["state"] == "ready")
    assert before["baseline"]["values"] == {"cpu":22}
    assert before["baseline"]["jobs"] == ["chat"]
    for extra in [{"id":"old","confirmed":True}, {"id":key}]:
        with pytest.raises(DesktopError):
            check.action({"action":"after", "change":"power", **extra})
    check.action({"action":"after", "change":"power", "id":key, "confirmed":True})
    after = poll(check, lambda d: "gendannet" in d["message"])
    assert after["comparison"]["values"]["cpu"] == 61 and plans.scheme == BALANCED
    recovered = PerformanceCheck(tmp_path, lambda: [], plans=plans)
    assert recovered.view() == after


def test_crash_recovery_respects_manual_change(tmp_path):
    plans = Plans()
    check = PerformanceCheck(tmp_path, lambda: [], plans=plans)
    check.update(id="old", state="after", restore=plans.offer())
    plans.scheme = "user-plan"
    restored = PerformanceCheck(tmp_path, lambda: [], plans=plans)
    assert plans.scheme == "user-plan" and "anden strømplan" in restored.view()["message"]


def test_chat_and_sensor_failure(tmp_path):
    check = PerformanceCheck(tmp_path, lambda: [], sample=lambda:{}, plans=Plans(), count=1)
    assert check.route({"message":"Min PC er blevet langsom igen"})["performance"]
    assert not check.route({"message":"Mit tilbud er langsomt på vej"})
    check.action({"action":"start","symptom":"Hakker"})
    assert "målinger" in poll(check, lambda d:d["state"] == "error")["message"]


def test_trial_window_identity_and_rollback(tmp_path):
    class Priority:
        restored = False
        def offer(self, window):
            return {"type":"priority", "pid":128, "started":90001, "name":"brave.exe", "label":"Brave"}
        def set(self, offer, *, undo=False):
            self.restored = undo
            return True

    check = PerformanceCheck(tmp_path, lambda:[], sample=lambda:{"cpu":15}, plans=Plans(), count=1)
    check.priority = Priority()
    check.update(id="w", state="ready", priorityOffer=check.priority.offer(None))
    with pytest.raises(DesktopError):
        check.action({"action":"after", "id":"w", "change":"priority"})
    check.action({"action":"after", "id":"w", "change":"priority", "confirmed":True})
    row = poll(check, lambda d:"gendannet" in d["message"])
    assert check.priority.restored and row["comparison"]["samples"] == 1


def test_spoken_followup_only_after_measurement_question(tmp_path):
    check = PerformanceCheck(tmp_path, lambda:[], sample=lambda:{"cpu":42}, plans=Plans(), count=1)
    message = {"message":"Når jeg åbner Brave", "history":[]}
    assert check.discuss(message) is None
    message["history"] = [{"role":"assistant", "content":check.route({"message":"Min computer er langsom"})["reply"]}]
    assert check.discuss(message)["performance"]
    poll(check, lambda d:d["state"] == "ready")
    assert "42 procent" in check.discuss({"message":"Hvad viste PC-målingen?"})["reply"]


@pytest.mark.skipif(os.name != "nt", reason="Uses a disposable Windows process")
def test_priority_on_disposable_process_restores_only_same_instance():
    import ctypes
    process = subprocess.Popen([sys.executable, "-c", "import time; time.sleep(20)"], creationflags=subprocess.CREATE_NO_WINDOW)
    control = WindowPriority()
    try:
        with control.process(process.pid) as (handle, name, started):
            control.APPS = {name}
            offer = {"pid":process.pid, "name":name, "started":started}
            assert ctypes.windll.kernel32.GetPriorityClass(handle) == control.NORMAL
            assert control.set(offer)
            assert not control.set(dict(offer, started=started + 1), undo=True)
            assert ctypes.windll.kernel32.GetPriorityClass(handle) == control.ABOVE_NORMAL
            assert control.set(offer, undo=True)
            assert ctypes.windll.kernel32.GetPriorityClass(handle) == control.NORMAL
    finally:
        process.terminate()
        process.wait(timeout=5)
