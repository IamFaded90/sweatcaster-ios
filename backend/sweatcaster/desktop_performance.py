"""Reproduce a slowdown and compare two short measurements on the same PC."""

import ctypes
from contextlib import contextmanager
import json
import os
from pathlib import Path
import re
import statistics
import subprocess
import threading
import time
from uuid import uuid4

from sweatcaster.desktop_runtime import DesktopError, HIDDEN


BALANCED = "381b4222-f694-41f0-9685-ff5bb260df2e"
PERFORMANCE = "8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c"
SAVER = "a1841308-3541-4fab-bc81-f71556f20b4a"
PLAN_NAMES = {BALANCED: "Balanceret", PERFORMANCE: "Høj ydeevne", SAVER: "Strømsparetilstand"}
GUID = re.compile(r"\b[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}\b", re.I)


class PowerPlans:
    def run(self, *args):
        if os.name != "nt":
            raise DesktopError("Windows-strømplaner er utilgængelige.")
        binary = Path(os.environ["SystemRoot"]) / "System32" / "powercfg.exe"
        try:
            return subprocess.run([str(binary), *args], capture_output=True, timeout=5, check=True,
                                  creationflags=HIDDEN).stdout.decode("ascii", "ignore").lower()
        except (OSError, subprocess.SubprocessError):
            raise DesktopError("Windows kunne ikke læse eller skifte strømplanen.") from None

    def current(self):
        match = GUID.search(self.run("/getactivescheme"))
        if not match:
            raise DesktopError("Windows oplyste ingen aktiv strømplan.")
        return match[0]

    def offer(self):
        current = self.current()
        target = {SAVER: BALANCED, BALANCED: PERFORMANCE}.get(current)
        if target and target in GUID.findall(self.run("/list")):
            return {"previous": current, "target": target, "label": PLAN_NAMES[target]}
        return None

    def activate(self, scheme):
        if scheme not in PLAN_NAMES:
            raise DesktopError("Strømplanen er ukendt.")
        self.run("/setactive", scheme)
        if self.current() != scheme:
            raise DesktopError("Windows bekræftede ikke den nye strømplan.")


def process_counters():
    """CPU time of accessible processes. Key by start time as Windows reuses PIDs."""
    if os.name != "nt":
        return {}
    from ctypes import wintypes as w
    kernel = ctypes.windll.kernel32
    pids = (w.DWORD * 8192)()
    copied = w.DWORD()
    if not kernel.K32EnumProcesses(pids, ctypes.sizeof(pids), ctypes.byref(copied)):
        return {}
    kernel.OpenProcess.restype = w.HANDLE
    result = {}
    def ticks(ft):
        return (ft.dwHighDateTime << 32) + ft.dwLowDateTime
    for pid in list(pids)[:copied.value // ctypes.sizeof(w.DWORD)]:
        handle = kernel.OpenProcess(0x1000, False, pid)  # PROCESS_QUERY_LIMITED_INFORMATION
        if not handle:
            continue
        try:
            start, end, sys_time, user_time = (w.FILETIME() for _ in range(4))
            if not kernel.GetProcessTimes(w.HANDLE(handle), *[ctypes.byref(t) for t in (start, end, sys_time, user_time)]):
                continue
            name, size = ctypes.create_unicode_buffer(1024), w.DWORD(1024)
            if kernel.QueryFullProcessImageNameW(w.HANDLE(handle), 0, name, ctypes.byref(size)):
                result[(pid, ticks(start))] = (Path(name.value).name[:80], ticks(sys_time) + ticks(user_time))
        finally:
            kernel.CloseHandle(w.HANDLE(handle))
    return result


def cpu_leaders(before, after, duration):
    if duration <= 0:
        return []
    totals = {}
    for key, (name, ticks) in after.items():
        if key in before:
            totals[name] = totals.get(name, 0) + max(0, ticks - before[key][1])
    denominator = duration * 10_000_000 * (os.cpu_count() or 1)
    return [{"name": name, "percent": round(100 * used / denominator, 1)}
            for name, used in sorted(totals.items(), key=lambda item: -item[1])[:4] if used / denominator >= .001]


class WindowPriority:
    NORMAL = 0x20
    ABOVE_NORMAL = 0x8000
    APPS = {"brave.exe", "chrome.exe", "firefox.exe", "msedge.exe", "notepad.exe", "winword.exe",
            "excel.exe", "powerpnt.exe", "acrord32.exe", "vlc.exe", "code.exe"}

    @contextmanager
    def process(self, pid, *, change=False):
        from ctypes import wintypes as w
        kernel = ctypes.windll.kernel32
        kernel.OpenProcess.restype = w.HANDLE
        handle = kernel.OpenProcess(0x1000 | (0x0200 if change else 0), False, pid)
        if not handle:
            if ctypes.windll.kernel32.GetLastError() == 87:   # process no longer exists
                yield None
                return
            raise DesktopError("Windows gav ikke adgang til det valgte program.")
        try:
            name, size = ctypes.create_unicode_buffer(1024), w.DWORD(1024)
            times = [w.FILETIME() for _ in range(4)]
            if not (kernel.QueryFullProcessImageNameW(w.HANDLE(handle), 0, name, ctypes.byref(size)) and
                    kernel.GetProcessTimes(w.HANDLE(handle), *[ctypes.byref(t) for t in times])):
                raise DesktopError("Det valgte program kan ikke længere kontrolleres.")
            started = (times[0].dwHighDateTime << 32) + times[0].dwLowDateTime
            yield (w.HANDLE(handle), Path(name.value).name.lower(), started)
        finally:
            kernel.CloseHandle(w.HANDLE(handle))

    def offer(self, window):
        from sweatcaster.window_capture import current
        if not window or not current(window):
            return None
        with self.process(window.pid) as process:
            if not process:
                return None
            handle, name, started = process
            if name in self.APPS and ctypes.windll.kernel32.GetPriorityClass(handle) == self.NORMAL:
                return {"type":"priority", "pid":window.pid, "started":started, "name":name,
                        "label":f"Midlertidig CPU-prioritet til {name}"}
        return None

    def set(self, offer, *, undo=False):
        with self.process(offer["pid"], change=True) as process:
            if process and process[1] == offer["name"] and process[1] in self.APPS and process[2] == offer["started"]:
                handle = process[0]
                expected, target = (self.ABOVE_NORMAL, self.NORMAL) if undo else (self.NORMAL, self.ABOVE_NORMAL)
                kernel = ctypes.windll.kernel32
                if kernel.GetPriorityClass(handle) == expected:
                    if kernel.SetPriorityClass(handle, target) and kernel.GetPriorityClass(handle) == target:
                        return True
                    raise DesktopError("Windows kunne ikke indstille programmets CPU-prioritet.")
            if undo:
                return False
            raise DesktopError("Det valgte program eller dets prioritet har ændret sig.")


def system_sample():
    from sweatcaster.pc_metrics import windows_load, nvidia
    cpu, used, total = windows_load()
    cards = nvidia()
    gpu = [c["percent"] for c in cards if c["percent"] is not None]
    return {"cpu": cpu, "ram": round(100 * used / total) if used is not None and total else None,
            "gpu": max(gpu, default=None)}


def window_delay(window):
    from ctypes import wintypes
    from sweatcaster.window_capture import current
    if not window or not current(window):
        return None
    start = time.perf_counter()
    result = ctypes.c_size_t()
    # WM_NULL is read-only. Bound a hung application's contribution to the sample.
    ok = ctypes.windll.user32.SendMessageTimeoutW(wintypes.HWND(window.hwnd), 0, 0, 0, 2, 500, ctypes.byref(result))
    return round((time.perf_counter() - start) * 1000, 1) if ok else None


class PerformanceCheck:
    def __init__(self, directory, jobs, *, sample=system_sample, plans=None, count=6, pause=0.65,
                 processes=None, recover=True):
        self.path = Path(directory) / "performance-check.json"
        self.jobs, self.sample, self.plans = jobs, sample, plans or PowerPlans()
        self.count, self.pause = count, pause
        self.processes = processes or (process_counters if sample is system_sample else dict)
        self.priority = WindowPriority()
        self.lock = threading.RLock()
        self.window = None
        try:
            self.row = json.loads(self.path.read_text(encoding="utf-8"))
        except FileNotFoundError:
            self.row = {}
        except (OSError, ValueError):
            self.row = {"state": "error", "message": "Den gamle måling kunne ikke læses."}
        if recover:
            self.recover()

    def recover(self):
        if self.row.get("restore"):
            self.restore()
        elif self.row.get("state") in {"before", "after"} or (self.row.get("window") and self.row.get("state") == "ready"):
            self.update(state="error", message="PC-målingen blev afbrudt. Start en ny måling.")

    def update(self, **fields):
        self.row.update(fields)
        self.path.parent.mkdir(parents=True, exist_ok=True)
        tmp = self.path.with_suffix(".tmp")
        tmp.write_text(json.dumps(self.row, ensure_ascii=False), encoding="utf-8")
        tmp.replace(self.path)

    def view(self):
        with self.lock:
            return {k: v for k, v in self.row.items() if k != "restore"}

    def restore(self):
        with self.lock:
            plan = self.row.get("restore")
            if not plan:
                return
            try:
                if plan.get("type") == "priority":
                    restored = self.priority.set(plan, undo=True)
                    message = "Programmets normale CPU-prioritet er gendannet." if restored else "Programmet er afsluttet eller har skiftet prioritet."
                elif self.plans.current() == plan["target"]:
                    self.plans.activate(plan["previous"])
                    message = "Den oprindelige strømplan er gendannet."
                else:
                    message = "Windows bruger allerede en anden strømplan."
            except DesktopError as exc:
                self.update(state="restoreNeeded", message=str(exc))
                return
            self.update(state="done" if self.row.get("comparison") else "error",
                        message=(self.row.get("message", "") + " " + message).strip(), restore=None)

    def action(self, body):
        action = body.get("action")
        with self.lock:
            state = self.row.get("state")
            if action == "start":
                if self.row.get("restore") or state in {"before", "after"}:
                    raise DesktopError("Afslut først den igangværende måling.")
                symptom = body.get("symptom")
                if not isinstance(symptom, str) or not symptom.strip() or len(symptom) > 500:
                    raise DesktopError("Beskriv, hvornår du mærker forsinkelsen.", 422)
                self.window = None
                if body.get("window"):
                    from sweatcaster.window_capture import list_windows
                    self.window = next((w for w in list_windows() if str(w.hwnd) == str(body["window"])), None)
                    if not self.window:
                        raise DesktopError("Det valgte vindue er lukket.")
                self.row = {"id": uuid4().hex, "symptom": symptom.strip(), "started": int(time.time()),
                            "window": self.window.title[:100] if self.window else None}
                self.measure("before")
            else:
                if not self.row.get("id") or body.get("id") != self.row["id"]:
                    raise DesktopError("Åbn den aktuelle PC-måling igen.")
                if action == "restore" and self.row.get("restore"):
                    self.restore()
                elif action == "after" and state == "ready":
                    if body.get("change") == "power":
                        offer = self.plans.offer()
                        if not offer or offer != self.row.get("offer") or body.get("confirmed") is not True:
                            raise DesktopError("Strømplanen har ændret sig. Mål igen, før den ændres.")
                        self.update(restore=offer, change=offer["label"])
                        try:
                            self.plans.activate(offer["target"])
                        except DesktopError:
                            self.restore()
                            raise
                    elif body.get("change") == "priority":
                        offer = self.priority.offer(self.window)
                        if not offer or offer != self.row.get("priorityOffer") or body.get("confirmed") is not True:
                            raise DesktopError("Vælg vinduet igen og begynd en ny måling.")
                        self.update(restore=offer, change=offer["label"])
                        try:
                            self.priority.set(offer)
                        except DesktopError:
                            self.restore()
                            raise
                    elif body.get("change") == "repeat":
                        self.update(change="Gentaget måling")
                    else:
                        raise DesktopError("Vælg hvordan målingen skal gentages.", 422)
                    self.measure("after")
                else:
                    raise DesktopError("Denne handling kan ikke bruges på den aktuelle måling.")
            return self.view()

    def measure(self, stage):
        self.update(state=stage, progress=0, message="Gentag det, der føles langsomt, mens Arian måler.")
        threading.Thread(target=self.collect, args=(self.row["id"], stage, self.window), daemon=True).start()

    def collect(self, key, stage, window):
        samples, active, unknown_jobs = [], set(), False
        try:
            t0, processes = time.monotonic(), self.processes()
            for index in range(self.count):
                sample = self.sample()
                sample["windowMs"] = window_delay(window) if window else None
                samples.append(sample)
                if index in (0, self.count - 1):
                    try:
                        active.update(str(j.get("kind") or "opgave")[:40] for j in self.jobs()
                                      if j.get("state") in {"queued", "working", "running"})
                    except Exception:
                        unknown_jobs = True
                with self.lock:
                    if self.row.get("id") != key or self.row.get("state") != stage:
                        return
                    self.row["progress"] = round(100 * (index + 1) / self.count)
                if index + 1 < self.count:
                    time.sleep(self.pause)
            values = {}
            for metric in ("cpu", "gpu", "ram", "windowMs"):
                points = [s[metric] for s in samples if isinstance(s.get(metric), (int, float))]
                if points:
                    values[metric] = round(statistics.median(points), 1)
            if not values:
                raise DesktopError("Windows leverede ingen målinger denne gang.")
            after = self.processes()
            result = {"values": values, "samples": len(samples), "jobs": sorted(active), "jobsUnavailable": unknown_jobs,
                      "processes": cpu_leaders(processes, after, time.monotonic() - t0)}
            with self.lock:
                if self.row.get("id") != key or self.row.get("state") != stage:
                    return
                if stage == "before":
                    try:
                        offer = self.plans.offer()
                    except DesktopError:
                        offer = None
                    try:
                        priority = self.priority.offer(window) if window else None
                    except DesktopError:
                        priority = None
                    self.update(state="ready", baseline=result, offer=offer, priorityOffer=priority, message="Første måling er klar.")
                else:
                    self.update(state="done", comparison=result, message="Begge målinger er klar.")
        except Exception as exc:
            with self.lock:
                if self.row.get("id") == key and self.row.get("state") == stage:
                    self.update(state="error", message=str(exc) if isinstance(exc, DesktopError) else "Målingen blev afbrudt.")
        finally:
            # A test plan lasts for one measurement, including errors and restarts.
            with self.lock:
                if stage == "after" and self.row.get("id") == key and self.row.get("restore"):
                    self.restore()

    @staticmethod
    def route(body):
        message = body.get("message", "")
        if isinstance(message, str) and re.search(r"\b(?:min |denne )?(?:pc|computer|windows)(?:['’]en|en)?\s+(?:(?:er|kører|føles|blevet)\s+)+(?:så |meget |lidt )?(?:langsom|træg)|\bmål (?:min )?pc", message, re.I):
            return {"reply": "Hvornår mærker du forsinkelsen? Åbn PC-målingen her, og gentag det samme arbejde før og efter.", "performance": True}

    def discuss(self, body):
        if not isinstance(body.get("message"), str):
            return None
        msg = body["message"].strip().strip(".!?")
        previous = body.get("history")
        previous = previous[-1] if isinstance(previous, list) and previous else {}
        if (isinstance(previous, dict) and previous.get("role") == "assistant"
                and str(previous.get("content", "")).startswith("Hvornår mærker du forsinkelsen?")
                and re.match(r"^(?:(?:det (?:sker|er) )?når|mens|ved|hver gang|især|hele tiden)\b", msg, re.I)):
            self.action({"action":"start", "symptom":msg})
            return {"reply":"Jeg måler nu. Gentag det, der føles langsomt. Spørg derefter »Hvad viste PC-målingen?«.", "performance":True}
        if not re.fullmatch(r"(?:hvad viste|vis|læs|forklar) (?:min |den seneste )?(?:pc[- ]måling(?:en)?|målingen af min pc)", msg, re.I):
            return None
        row = self.view()
        if not row.get("baseline"):
            return {"reply":row.get("message", "Der er ingen PC-måling endnu."), "performance":True}
        phases = []
        for key, name in (("baseline", "Første måling"), ("comparison", "Anden måling")):
            if entry := row.get(key):
                cpu = entry["values"].get("cpu")
                top = entry.get("processes") or []
                detail = f"CPU lå på {cpu} procent" if cpu is not None else "CPU-forbruget var ukendt"
                if top:
                    detail += f". {top[0]['name']} brugte mest CPU blandt de målte programmer"
                phases.append(name + ". " + detail + ".")
        return {"reply":" ".join(phases), "performance":True}
