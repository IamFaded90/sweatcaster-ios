"""Start the installed ComfyUI once and verify its local video modes for FadedAI."""

from __future__ import annotations

import argparse
import ctypes
import errno
import json
import os
import socket
import subprocess
import time
from contextlib import contextmanager
from ctypes import wintypes
from http.client import HTTPConnection, HTTPException
from pathlib import Path
from tempfile import NamedTemporaryFile


HOST = "127.0.0.1"
PORT = 8188
LOCK = r"Local\FadedAI-ComfyUI-8188"
RECEIPT = ".fadedai-comfy-start.json"
ENGINE_LOG = "fadedai-image-engine.log"
COMMON = ("CreateVideo", "SaveVideo", "VAEDecodeTiled")
LTX = ("EmptyLTXVLatentVideo", "LTXVImgToVideo", "LTXVConditioning", "SamplerCustom", "KSamplerSelect")
WAN = ("Wan22ImageToVideoLatent", "ModelSamplingSD3", "KSampler")


def get_json(path: str):
    # A direct connection avoids system proxies and ignores redirects from an unknown listener.
    connection = HTTPConnection(HOST, PORT, timeout=1.5)
    try:
        connection.request("GET", path)
        with connection.getresponse() as response:
            if response.status != 200:
                raise ValueError("ComfyUI startup probe returned an unexpected status.")
            data = response.read(250_001)
    except HTTPException as error:
        raise ValueError("ComfyUI startup probe returned an invalid response.") from error
    finally:
        connection.close()
    if len(data) > 250_000:
        raise ValueError("ComfyUI response exceeded the startup probe limit.")
    reply = json.loads(data)
    if not isinstance(reply, dict):
        raise ValueError("ComfyUI response was not a dictionary.")
    return reply


def engine_ready() -> bool:
    try:
        system = get_json("/system_stats").get("system")
        return isinstance(system, dict) and isinstance(system.get("comfyui_version"), str) and bool(system["comfyui_version"])
    except (OSError, ValueError):
        return False


def port_available() -> bool:
    # A refused/timed-out connection cannot distinguish an old process releasing
    # the socket from a busy listener. Ask Windows whether it can bind exclusively.
    with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as probe:
        exclusive = getattr(socket, "SO_EXCLUSIVEADDRUSE", None)
        if exclusive is not None:
            probe.setsockopt(socket.SOL_SOCKET, exclusive, 1)
        try:
            probe.bind((HOST, PORT))
            return True
        except TimeoutError:
            return False
        except OSError as error:
            if error.errno in (errno.EADDRINUSE, errno.EACCES) or getattr(error, "winerror", None) in (10013, 10048):
                return False
            raise


def wait_for_port(seconds):
    deadline = time.monotonic() + seconds
    while True:
        if port_available():
            return "available"
        if engine_ready():
            return "ready"
        remaining = deadline - time.monotonic()
        if remaining <= 0:
            return "unavailable"
        time.sleep(min(0.5, remaining))


def video_modes() -> tuple[bool, bool]:
    schemas = {}

    def schema(name):
        if name not in schemas:
            schemas[name] = get_json(f"/object_info/{name}").get(name, {})
        return schemas[name]

    def offers(node, field, name):
        choices = schema(node).get("input", {}).get("required", {}).get(field) or []
        if not choices:
            return False
        if isinstance(choices[0], list):
            return name in choices[0]
        return len(choices) > 1 and isinstance(choices[1], dict) and name in (choices[1].get("options") or [])

    if not all(schema(node) for node in COMMON):
        return False, False
    ltx = all(schema(node) for node in LTX) and (
        offers("CheckpointLoaderSimple", "ckpt_name", "ltxv-2b-0.9.8-distilled-fp8.safetensors")
        and offers("CLIPLoader", "clip_name", "t5xxl_fp8_e4m3fn_scaled.safetensors") and schema("ManualSigmas")
        or offers("CheckpointLoaderSimple", "ckpt_name", "ltx-video-2b-v0.9.5.safetensors")
        and offers("CLIPLoader", "clip_name", "t5xxl_fp16.safetensors") and schema("LTXVScheduler")
    )
    wan = all(schema(node) for node in WAN) and (
        offers("UNETLoader", "unet_name", "wan2.2_ti2v_5B_fp16.safetensors")
        and offers("CLIPLoader", "clip_name", "umt5_xxl_fp8_e4m3fn_scaled.safetensors")
        and offers("VAELoader", "vae_name", "wan2.2_vae.safetensors")
    )
    return bool(ltx), bool(wan)


def report_ready() -> int:
    print("ComfyUI · Billed- og videomotoren svarer på PC’en.", flush=True)
    try:
        fast, detailed = video_modes()
    except (OSError, ValueError, TypeError, AttributeError):
        print("PC-video · Kunne ikke kontrollere videomodellerne endnu.", flush=True)
        return 2
    print(f"PC-video · LTX: {'klar' if fast else 'mangler model eller node'}. "
          f"Wan 2.2: {'klar' if detailed else 'mangler model eller node'}.", flush=True)
    return 0 if fast or detailed else 2


def _windows_api(name, arguments, result):
    method = getattr(ctypes.WinDLL("kernel32", use_last_error=True), name)
    method.argtypes, method.restype = arguments, result
    return method


@contextmanager
def startup_lock(seconds):
    close = _windows_api("CloseHandle", [wintypes.HANDLE], wintypes.BOOL)
    create = _windows_api("CreateMutexW", [ctypes.c_void_p, wintypes.BOOL, wintypes.LPCWSTR], wintypes.HANDLE)
    await_lock = _windows_api("WaitForSingleObject", [wintypes.HANDLE, wintypes.DWORD], wintypes.DWORD)
    release = _windows_api("ReleaseMutex", [wintypes.HANDLE], wintypes.BOOL)
    handle = create(None, False, LOCK)
    if not handle:
        raise ctypes.WinError(ctypes.get_last_error())
    acquired = False
    try:
        state = await_lock(handle, int(seconds * 1000))
        if state not in (0, 0x80, 0x102):
            raise ctypes.WinError(ctypes.get_last_error())
        acquired = state in (0, 0x80)
        yield acquired
    finally:
        if acquired:
            release(handle)
        close(handle)


def process_stamp(pid):
    """Use Windows creation time to distinguish an owned startup from a recycled PID."""
    open_process = _windows_api("OpenProcess", [wintypes.DWORD, wintypes.BOOL, wintypes.DWORD], wintypes.HANDLE)
    close = _windows_api("CloseHandle", [wintypes.HANDLE], wintypes.BOOL)
    await_exit = _windows_api("WaitForSingleObject", [wintypes.HANDLE, wintypes.DWORD], wintypes.DWORD)
    timestamps = [wintypes.FILETIME() for _ in range(4)]
    get_times = _windows_api("GetProcessTimes", [wintypes.HANDLE] + [ctypes.POINTER(wintypes.FILETIME)] * 4,
                             wintypes.BOOL)
    handle = open_process(0x00101000, False, pid)  # SYNCHRONIZE | PROCESS_QUERY_LIMITED_INFORMATION
    if not handle:
        error = ctypes.get_last_error()
        if error == 87:  # ERROR_INVALID_PARAMETER: no such PID.
            return None
        raise ctypes.WinError(error)
    try:
        state = await_exit(handle, 0)
        if state == 0:
            return None
        if state != 0x102 or not get_times(handle, *(ctypes.byref(stamp) for stamp in timestamps)):
            raise ctypes.WinError(ctypes.get_last_error())
        created = timestamps[0]
        return (created.dwHighDateTime << 32) + created.dwLowDateTime
    finally:
        close(handle)


def starting_pid(root):
    try:
        receipt = json.loads((root / RECEIPT).read_text(encoding="utf-8"))
        pid, stamp = receipt.get("pid"), receipt.get("started")
    except FileNotFoundError:
        return None
    except (ValueError, AttributeError):
        return None
    if type(pid) is int and 0 < pid < 2**32 and type(stamp) is int and stamp == process_stamp(pid):
        return pid
    return None


def record_start(root, child):
    stamp = process_stamp(child.pid)
    if stamp is None:
        return
    temp = None
    try:
        with NamedTemporaryFile(mode="w", encoding="utf-8", dir=root, prefix=RECEIPT, delete=False) as file:
            temp = Path(file.name)
            json.dump({"pid": child.pid, "started": stamp}, file)
        temp.replace(root / RECEIPT)
    finally:
        if temp:
            temp.unlink(missing_ok=True)


def spawn_engine(root):
    python = root / ".venv" / "Scripts" / "python.exe"
    main = root / "main.py"
    if not python.is_file() or not main.is_file():
        raise FileNotFoundError("ComfyUI-installationen til PC-billeder og video blev ikke fundet.")
    # The installed ComfyUI reads extra_model_paths.yaml in this working directory.
    args = [str(python), "-B", str(main), "--listen", HOST, "--port", str(PORT),
            "--reserve-vram", "1.0", "--disable-all-custom-nodes", "--disable-api-nodes"]
    with (root / ENGINE_LOG).open("ab") as log:
        log.write(time.strftime("\n[FadedAI] Starter ComfyUI %Y-%m-%d %H:%M:%S\n").encode("ascii"))
        log.flush()
        return subprocess.Popen(args, cwd=root, stdin=subprocess.DEVNULL, stdout=log, stderr=subprocess.STDOUT,
                                creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0))


def wait_ready(seconds, active):
    deadline = time.monotonic() + seconds
    while True:
        if engine_ready():
            return True
        remaining = deadline - time.monotonic()
        if remaining <= 0 or not active():
            return False
        time.sleep(min(0.5, remaining))


def main(root: Path, *, check=False, wait_seconds=18) -> int:
    if engine_ready():
        return report_ready()
    if check:
        print("ComfyUI · Endnu ingen bekræftet status på PC’en.", flush=True)
        return 1
    try:
        with startup_lock(wait_seconds) as acquired:
            if engine_ready():
                return report_ready()
            if not acquired:
                print("ComfyUI · En anden start er i gang. FadedAI fortsætter.", flush=True)
                return 3
            previous = starting_pid(root)
            if previous is not None:
                if wait_ready(wait_seconds, lambda: starting_pid(root) == previous):
                    return report_ready()
                if starting_pid(root) == previous:
                    print("ComfyUI · Motoren starter stadig. FadedAI fortsætter.", flush=True)
                    return 3
            for attempt in range(2):
                port_state = wait_for_port(min(wait_seconds, 8))
                if port_state == "ready":
                    return report_ready()
                if port_state == "unavailable":
                    print(f"ComfyUI · Port {PORT} svarer uden bekræftet ComfyUI-status. Tjenesten bliver urørt.", flush=True)
                    return 1
                child = spawn_engine(root)
                record_start(root, child)
                if wait_ready(wait_seconds, lambda: child.poll() is None):
                    return report_ready()
                if child.poll() is None:
                    print("ComfyUI · Motoren starter stadig. FadedAI fortsætter.", flush=True)
                    return 3
                if attempt == 0:
                    print("ComfyUI · Motoren stoppede under opstart. Prøver én gang mere.", flush=True)
                    time.sleep(0.4)
        print(f"ComfyUI · Motoren stoppede igen. Se {ENGINE_LOG}.", flush=True)
    except FileNotFoundError as error:
        print(f"ComfyUI · {error}", flush=True)
    except (OSError, ValueError) as error:
        print(f"ComfyUI · Kunne ikke kontrollere opstarten ({type(error).__name__}). Se {ENGINE_LOG}.", flush=True)
    return 1


def start_animation(root: Path, *, check=False):
    """Launch the optional isolated provider without delaying the main bridge."""
    if check or os.name != "nt" or not (root.parent / "FadedBot-media").is_dir():
        return
    script = Path(__file__).with_name("start_animatediff.ps1")
    if not script.is_file():
        script = script.parent.parent / "tools" / script.name
    if not script.is_file():
        print("AnimateDiff: startscript mangler.", flush=True)
        return
    shell = Path(os.environ["SystemRoot"]) / "System32/WindowsPowerShell/v1.0/powershell.exe"
    try:
        with (root.parent / "FadedBot-media/animation-start.log").open("ab") as log:
            subprocess.Popen([str(shell), "-NoProfile", "-NonInteractive", "-WindowStyle", "Hidden",
                              "-ExecutionPolicy", "RemoteSigned", "-File", str(script), "-Root", str(root.parent)],
                             stdin=subprocess.DEVNULL, stdout=log, stderr=subprocess.STDOUT,
                             creationflags=subprocess.CREATE_NO_WINDOW)
    except OSError as exc:
        print(f"AnimateDiff: {exc}. FadedAI fortsætter.", flush=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("root", type=Path)
    parser.add_argument("--check", action="store_true", help="Kontrollér en eksisterende motor uden at starte noget.")
    parser.add_argument("--wait-seconds", type=int, choices=range(3, 46), default=18, metavar="3..45")
    args = parser.parse_args()
    start_animation(args.root.resolve(), check=args.check)
    raise SystemExit(main(args.root.resolve(), check=args.check, wait_seconds=args.wait_seconds))
