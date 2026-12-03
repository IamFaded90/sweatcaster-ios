"""Cooperative shutdown of the installed PC service on its dedicated Windows console."""

import ctypes
from ctypes import wintypes
import json
import os
from pathlib import Path
import re
import socket
import struct
import subprocess
import sys
import time
from urllib.parse import urlsplit
from urllib.request import ProxyHandler, build_opener

from sweatcaster.desktop_runtime import DesktopError, HIDDEN, NoRedirect


_UNVERIFIED = "Windows kunne ikke bekræfte den eksisterende FadedAI-proces."
_SHARED_CONSOLE = "PC-tjenesten deler et konsolvindue. Luk den fra det vindue, den blev startet i."
_NOT_STOPPED = "PC-tjenesten svarer stadig. Lad den afslutte sit arbejde, og prøv igen."
_ROOT = Path(os.environ.get("SystemRoot", r"C:\Windows"))
_POWERSHELL = _ROOT / "System32" / "WindowsPowerShell" / "v1.0" / "powershell.exe"


def _snapshot(port):
    script = r"""
$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [Text.UTF8Encoding]::new($false)
$owners = @(Get-NetTCPConnection -State Listen | Where-Object {
    $_.LocalPort -eq %d -and $_.LocalAddress -in @('0.0.0.0','127.0.0.1')
} | Select-Object -ExpandProperty OwningProcess -Unique)
if ($owners.Count -ne 1) { '[]'; exit }
$nextId = $owners[0]
$items = @(for ($n = 0; $n -lt 3 -and $nextId; $n++) {
    $item = Get-CimInstance Win32_Process -Filter "ProcessId=$nextId"
    if (!$item -or !$item.CreationDate) { break }
    [ordered]@{
        pid = $item.ProcessId; started = $item.CreationDate.ToUniversalTime().Ticks.ToString()
        executable = $item.ExecutablePath; command = $item.CommandLine
    }
    $nextId = $item.ParentProcessId
})
ConvertTo-Json -InputObject $items -Compress
""" % port
    try:
        result = subprocess.run(
            [str(_POWERSHELL), "-NoProfile", "-NonInteractive", "-Command", script],
            stdin=subprocess.DEVNULL, capture_output=True, encoding="utf-8", errors="replace",
            timeout=10, creationflags=HIDDEN, check=True,
        )
        return json.loads(result.stdout)
    except (OSError, ValueError, subprocess.SubprocessError):
        raise DesktopError(_UNVERIFIED) from None


def _same_path(actual, expected):
    return bool(actual) and os.path.normcase(os.path.normpath(actual)) == os.path.normcase(os.fspath(expected))


def _command_args(command):
    if not command:
        return ()
    shell = ctypes.WinDLL("shell32", use_last_error=True)
    split = shell.CommandLineToArgvW
    split.argtypes = [wintypes.LPCWSTR, ctypes.POINTER(ctypes.c_int)]
    split.restype = ctypes.POINTER(wintypes.LPWSTR)
    count = ctypes.c_int()
    parsed = split(command, ctypes.byref(count))
    if not parsed:
        return ()
    try:
        return tuple(parsed[:count.value])
    finally:
        free = ctypes.WinDLL("kernel32", use_last_error=True).LocalFree
        free.argtypes = [wintypes.HLOCAL]
        free(parsed)


def _bat_launcher(process, root):
    if not _same_path(process["executable"], _ROOT / "System32" / "cmd.exe"):
        return False
    match = re.fullmatch(r'(?is)(?:"[^"]+"|\S+)\s+(?:/d\s+)?(?:/s\s+)?/c\s+(.+?)\s*', process["command"] or "")
    if not match:
        return False
    launch = match[1].strip('" ').strip()
    return launch.casefold() == "start-fadedai.bat" or _same_path(launch, root / "Start-FadedAI.bat")


def _verified_listener(root, port):
    processes = _snapshot(port)
    if not isinstance(processes, list) or not processes:
        raise DesktopError(_UNVERIFIED)
    listener = processes[0]
    venv = root / ".venv" / "Scripts" / "python.exe"
    verified = [listener]
    # Windows venv's redirector remains as the native Python listener's parent.
    if not _same_path(listener["executable"], venv):
        if len(processes) < 2:
            raise DesktopError(_UNVERIFIED)
        parent = processes[1]
        listener_args = _command_args(listener["command"])
        parent_args = _command_args(parent["command"])
        if (not _same_path(parent["executable"], venv) or not listener["executable"]
                or Path(listener["executable"]).name.casefold() != "python.exe"
                or len(parent_args) < 2 or listener_args[1:] != parent_args[1:]):
            raise DesktopError(_UNVERIFIED)
        verified.append(parent)
    if len(processes) > len(verified):
        launcher = processes[len(verified)]
        if _bat_launcher(launcher, root):
            verified.append(launcher)
    result = []
    for row in verified:
        pid, started = row["pid"], row["started"]
        if type(pid) is not int or pid < 1 or not started.isdecimal():
            raise DesktopError(_UNVERIFIED)
        if result and int(started) > int(result[-1][1]):
            raise DesktopError(_UNVERIFIED)
        result.append([pid, started])
    return result


def _send_break(allowed):
    kernel = ctypes.WinDLL("kernel32", use_last_error=True)
    kernel.FreeConsole()
    if not kernel.AttachConsole(allowed[0][0]):
        raise DesktopError(_SHARED_CONSOLE)
    callback_type = ctypes.WINFUNCTYPE(wintypes.BOOL, wintypes.DWORD)
    callback = callback_type(lambda _event: True)
    try:
        members = (wintypes.DWORD * 32)()
        count = kernel.GetConsoleProcessList(members, len(members))
        if not 0 < count <= len(members):
            raise DesktopError(_SHARED_CONSOLE)
        console = set(members[:count])
        if allowed[0][0] not in console or console - {os.getpid(), *(row[0] for row in allowed)}:
            raise DesktopError(_SHARED_CONSOLE)
        if not kernel.SetConsoleCtrlHandler(callback, True) or not kernel.GenerateConsoleCtrlEvent(1, 0):
            raise DesktopError(_UNVERIFIED)
        # Keep the protected helper attached while the console delivers SIGBREAK.
        time.sleep(0.35)
    finally:
        kernel.FreeConsole()


def _console_helper():
    try:
        data = json.loads(sys.stdin.read())
        verified = _verified_listener(Path(data["root"]), data["port"])
        if verified != data["allowed"]:
            raise DesktopError(_UNVERIFIED)
        _send_break(verified)
    except DesktopError as exc:
        print(json.dumps({"error": str(exc)}))
        return 1
    except (OSError, ValueError, AttributeError, KeyError, TypeError):
        return 1
    return 0


def _signal(root, port, allowed):
    python = Path(sys.executable).with_name("python.exe")
    try:
        result = subprocess.run(
            [str(python), "-B", "-c",
             "from sweatcaster.desktop_power import _console_helper; raise SystemExit(_console_helper())"],
            cwd=Path(__file__).resolve().parents[1], capture_output=True, encoding="utf-8", timeout=15,
            input=json.dumps({"root": str(root), "port": port, "allowed": allowed}),
            creationflags=HIDDEN,
        )
    except (OSError, subprocess.SubprocessError):
        raise DesktopError(_UNVERIFIED) from None
    if result.returncode:
        try:
            reason = json.loads(result.stdout)["error"]
        except (ValueError, KeyError, TypeError):
            reason = _UNVERIFIED
        raise DesktopError(reason if reason == _SHARED_CONSOLE else _UNVERIFIED)


def _listening(port):
    # A probe to a closed loopback port can time out on Windows. The listener
    # table distinguishes a real shutdown from a temporarily unresponsive API.
    try:
        read = ctypes.WinDLL("iphlpapi", use_last_error=True).GetExtendedTcpTable
        read.argtypes = [ctypes.c_void_p, ctypes.POINTER(wintypes.DWORD), wintypes.BOOL,
                         wintypes.ULONG, ctypes.c_int, wintypes.ULONG]
        read.restype = wintypes.DWORD
        size = wintypes.DWORD()
        if read(None, ctypes.byref(size), False, socket.AF_INET, 3, 0) != 122:
            raise OSError("Unable to size Windows TCP listener table")
        for _ in range(3):
            if not 4 <= size.value <= 16_000_000:
                break
            data = ctypes.create_string_buffer(size.value)
            result = read(data, ctypes.byref(size), False, socket.AF_INET, 3, 0)
            if result == 122:
                continue
            if result != 0:
                break
            count, = struct.unpack_from("<I", data)
            row = struct.Struct("<6I")
            if 4 + count * row.size > len(data):
                break
            return any(address in {0, 0x0100007f} and socket.ntohs(local_port & 0xFFFF) == port
                       for _state, address, local_port, _remote, _remote_port, _pid
                       in row.iter_unpack(memoryview(data)[4:4 + count * row.size]))
        raise OSError("Unable to read Windows TCP listener table")
    except OSError:
        raise DesktopError("Windows kunne ikke bekræfte status på PC-tjenesten.") from None


def stop_backend(backend, check_idle=lambda: None):
    """Request uvicorn shutdown, then verify the paired port has closed."""
    origin = urlsplit(backend.origin)
    if os.name != "nt" or origin.hostname != "127.0.0.1" or not origin.port or not backend.root:
        raise DesktopError(_UNVERIFIED)
    if not _listening(origin.port):
        return
    if not backend.healthy(paired=True):
        raise DesktopError(_UNVERIFIED)
    root = Path(backend.root).resolve()
    allowed = _verified_listener(root, origin.port)
    if check_idle() is False:
        raise DesktopError("Vent til de aktive FadedAI-opgaver er færdige.")
    _signal(root, origin.port, allowed)
    deadline = time.monotonic() + 15
    while time.monotonic() < deadline:
        try:
            if not _listening(origin.port):
                return
        except DesktopError:
            # Windows may reset or temporarily reject a probe while the listener drains.
            pass
        time.sleep(0.25)
    raise DesktopError(_NOT_STOPPED)


def check_render_queues():
    opener = build_opener(ProxyHandler({}), NoRedirect())
    for port in (8188, 8190):
        if not _listening(port):
            continue
        try:
            with opener.open(f"http://127.0.0.1:{port}/queue", timeout=4) as response:
                data = response.read(500_001)
            if len(data) > 500_000:
                raise ValueError("queue response too large")
            queue = json.loads(data)
            pending, running = queue["queue_pending"], queue["queue_running"]
            if not isinstance(pending, list) or not isinstance(running, list):
                raise ValueError("invalid queue")
        except (OSError, ValueError, TypeError, KeyError):
            raise DesktopError("Billed- eller videokøen kunne ikke kontrolleres. Prøv igen om lidt.") from None
        if pending or running:
            raise DesktopError("Billed- eller videomotoren arbejder. Vent til køen er tom, før du slukker FadedAI.")
