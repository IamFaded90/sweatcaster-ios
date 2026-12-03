"""Two registered shortcuts, without global mouse or keyboard hooks."""

import ctypes
from ctypes import wintypes as wt
import os
from pathlib import PureWindowsPath
from threading import Event, Thread
from time import monotonic

from sweatcaster import window_capture


def foreground():
    if os.name != "nt":
        return None
    user = ctypes.windll.user32
    user.GetForegroundWindow.restype = wt.HWND
    hwnd = user.GetForegroundWindow()
    return window_capture._window(hwnd) if hwnd else None


def executable(window):
    kernel = ctypes.windll.kernel32
    kernel.OpenProcess.argtypes = [wt.DWORD, wt.BOOL, wt.DWORD]
    kernel.OpenProcess.restype = wt.HANDLE
    handle = kernel.OpenProcess(0x1000, False, window.pid)
    if not handle:
        return ""
    try:
        length = wt.DWORD(32768)
        path = ctypes.create_unicode_buffer(length.value)
        success = kernel.QueryFullProcessImageNameW(wt.HANDLE(handle), 0, path, ctypes.byref(length))
        return str(PureWindowsPath(path.value)).casefold() if success else ""
    finally:
        kernel.CloseHandle(wt.HANDLE(handle))


def our_window(window):
    return ((window.kind.startswith("Chrome_WidgetWin") or window.kind == "MozillaWindowClass") and
            (window.title == "FadedAI · Windows" or window.title.startswith(("FadedAI · Windows - ", "FadedAI · Windows – "))))


class DesktopHotkeys:
    def __init__(self):
        self.closing = Event()
        self.shortcut = False
        self.mark_shortcut = False
        self.thread = None

    def start(self, summon, teaching, mark, open_app):
        if self.thread is not None or os.name != "nt":
            return
        self.thread = Thread(target=self._serve, args=(summon, teaching, mark, open_app),
                             name="fadedai-windows-shortcuts", daemon=True)
        self.thread.start()

    def close(self):
        self.closing.set()
        if self.thread:
            self.thread.join(timeout=1)

    def _serve(self, summon, teaching, mark, open_app):
        user = ctypes.windll.user32
        modifiers = 0x4000 | 1 | 2  # no repeat, Alt, Ctrl
        self.shortcut = bool(user.RegisterHotKey(None, 1, modifiers, 0x20))
        attempted = False
        last_start = -100.
        msg = wt.MSG()
        try:
            while not self.closing.is_set():
                active = teaching()
                if active and not attempted:
                    self.mark_shortcut = bool(user.RegisterHotKey(None, 2, modifiers, 0x77))
                elif not active and self.mark_shortcut:
                    user.UnregisterHotKey(None, 2)
                    self.mark_shortcut = False
                attempted = active
                while user.PeekMessageW(ctypes.byref(msg), None, 0x0312, 0x0312, 1):
                    try:
                        if msg.wParam == 1:
                            window = foreground()
                            if window and not our_window(window):
                                summon(window)
                            app = next((w for w in window_capture.list_windows() if our_window(w)), None)
                            if app:
                                window_capture.restore(app)
                                user.SetForegroundWindow(wt.HWND(app.hwnd))
                            elif monotonic() - last_start >= 5:
                                last_start = monotonic()
                                open_app()
                        elif msg.wParam == 2 and teaching():
                            point = wt.POINT()
                            if user.GetPhysicalCursorPos(ctypes.byref(point)):
                                mark(point.x, point.y)
                    except (OSError, ValueError):
                        continue
                self.closing.wait(.1)
        finally:
            if self.mark_shortcut:
                user.UnregisterHotKey(None, 2)
                self.mark_shortcut = False
            if self.shortcut:
                user.UnregisterHotKey(None, 1)
                self.shortcut = False
