"""Windows display capture/input for an explicitly started Live PC session."""
import ctypes
from ctypes import wintypes as wt
import math
import os


KEYS = {"enter": 13, "tab": 9, "escape": 27, "backspace": 8, "delete": 46,
        "left": 37, "up": 38, "right": 39, "down": 40, "home": 36, "end": 35,
        "space": 32, "ctrl+a": 65, "ctrl+c": 67, "ctrl+v": 86, "ctrl+l": 76,
        "ctrl+z": 90, "ctrl+s": 83, "alt+tab": 9, "win": 91}


def displays():
    if os.name != "nt":
        raise OSError("Live PC kræver Windows.")
    from mss import MSS
    with MSS() as screen:
        return [dict(id=i, title=f"Skærm {i}", **dict(rect))
                for i, rect in enumerate(screen.monitors[1:], 1)]


def validate_input(raw):
    if not isinstance(raw, dict):
        raise ValueError("Handlingen mangler.")
    kind = raw.get("type")
    action = {"type": kind}
    if kind in {"move", "click", "doubleClick", "rightClick", "down", "up", "scroll"}:
        for axis in ("x", "y"):
            value = raw.get(axis)
            if type(value) not in (int, float) or not math.isfinite(value) or not 0 <= value <= 1:
                raise ValueError("Trykket ligger uden for skærmen.")
            action[axis] = value
        if kind == "scroll":
            amount = raw.get("amount")
            if type(amount) is not int or not -8 <= amount <= 8 or not amount:
                raise ValueError("Ugyldig rulning.")
            action["amount"] = amount
    elif kind == "key":
        if not isinstance(raw.get("key"), str) or raw["key"] not in KEYS:
            raise ValueError("Tasten er ikke understøttet.")
        action["key"] = raw["key"]
    elif kind == "type":
        value = raw.get("text")
        if not isinstance(value, str) or not 1 <= len(value) <= 1000 or any(ord(c) < 32 for c in value):
            raise ValueError("Skriv 1–1.000 tegn uden kontroltegn.")
        action["text"] = value
    elif kind != "release":
        raise ValueError("Ukendt handling.")
    return action


class DesktopInput:
    def __init__(self, display):
        self.display = display
        self.pressed = False

    def _ready(self):
        # Do not send input to a lock screen / secure desktop or a changed layout.
        user = ctypes.windll.user32
        user.OpenInputDesktop.restype = wt.HANDLE
        desktop = user.OpenInputDesktop(0, False, 0x0100)
        if not desktop:
            raise OSError("PC’en er låst eller viser en beskyttet Windows-dialog.")
        user.CloseDesktop(wt.HANDLE(desktop))
        current = next((item for item in displays() if item["id"] == self.display["id"]), None)
        if current != self.display:
            raise OSError("Skærmopsætningen er ændret. Forbind igen.")
        return user

    def release(self):
        if self.pressed:
            ctypes.windll.user32.mouse_event(0x0004, 0, 0, 0, 0)
            self.pressed = False

    def perform(self, action):
        if action["type"] == "release":
            self.release()
            return
        user = self._ready()
        kind = action["type"]
        if "x" in action:
            rect = self.display
            x = rect["left"] + round(action["x"] * (rect["width"] - 1))
            y = rect["top"] + round(action["y"] * (rect["height"] - 1))
            if not user.SetCursorPos(x, y):
                raise OSError("Windows kunne ikke flytte markøren.")
            if kind == "down":
                if not self.pressed:
                    user.mouse_event(0x0002, 0, 0, 0, 0); self.pressed = True
            elif kind == "up":
                self.release()
            elif kind in {"click", "doubleClick", "rightClick"}:
                self.release()
                down, up = (0x0008, 0x0010) if kind == "rightClick" else (0x0002, 0x0004)
                for _ in range(2 if kind == "doubleClick" else 1):
                    user.mouse_event(down, 0, 0, 0, 0)
                    user.mouse_event(up, 0, 0, 0, 0)
            elif kind == "scroll":
                user.mouse_event(0x0800, 0, 0, action["amount"] * 120, 0)
        elif kind == "key":
            key = action["key"]
            modifier = 17 if key.startswith("ctrl+") else (18 if key.startswith("alt+") else None)
            try:
                if modifier: user.keybd_event(modifier, 0, 0, 0)
                user.keybd_event(KEYS[key], 0, 0, 0)
                user.keybd_event(KEYS[key], 0, 2, 0)
            finally:
                if modifier: user.keybd_event(modifier, 0, 2, 0)
        elif kind == "type":
            self._type(user, action["text"])

    @staticmethod
    def _type(user, text):
        class Keyboard(ctypes.Structure):
            _fields_ = [("vk", wt.WORD), ("scan", wt.WORD), ("flags", wt.DWORD),
                        ("time", wt.DWORD), ("extra", ctypes.c_size_t)]
        class Mouse(ctypes.Structure):
            _fields_ = [("dx", wt.LONG), ("dy", wt.LONG), ("data", wt.DWORD),
                        ("flags", wt.DWORD), ("time", wt.DWORD), ("extra", ctypes.c_size_t)]
        class Payload(ctypes.Union):
            _fields_ = [("keyboard", Keyboard), ("mouse", Mouse)]
        class Input(ctypes.Structure):
            _fields_ = [("type", wt.DWORD), ("payload", Payload)]
        units = text.encode("utf-16-le")
        for i in range(0, len(units), 2):
            code = int.from_bytes(units[i:i + 2], "little")
            pair = (Input * 2)(Input(1, Payload(keyboard=Keyboard(0, code, 4, 0, 0))),
                               Input(1, Payload(keyboard=Keyboard(0, code, 6, 0, 0))))
            if user.SendInput(2, pair, ctypes.sizeof(Input)) != 2:
                raise OSError("Windows afviste indtastningen.")
