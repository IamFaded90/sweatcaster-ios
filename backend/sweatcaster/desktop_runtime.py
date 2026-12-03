"""Local Windows launcher and client for the existing FadedAI PC service."""

import json
import os
from pathlib import Path
import re
import subprocess
from tempfile import NamedTemporaryFile
from threading import Lock, Thread
import time
import tomllib
from urllib.error import HTTPError, URLError
from urllib.parse import urlsplit
from urllib.request import HTTPRedirectHandler, ProxyHandler, Request, build_opener
import webbrowser


BACKEND = "http://127.0.0.1:8765"
HIDDEN = getattr(subprocess, "CREATE_NO_WINDOW", 0)
MAX_MEDIA = 100_000_000


class DesktopError(Exception):
    def __init__(self, message, status=409):
        super().__init__(message)
        self.status = status


class DesktopConnectionError(DesktopError):
    """The client did not receive an HTTP response from the PC service."""


class NoRedirect(HTTPRedirectHandler):
    def redirect_request(self, *args, **kwargs):
        return None


def atomic_write(path, data):
    path.parent.mkdir(parents=True, exist_ok=True)
    staged = None
    try:
        with NamedTemporaryFile(dir=path.parent, delete=False) as stream:
            staged = Path(stream.name)
            stream.write(data)
        staged.replace(path)
    finally:
        if staged is not None:
            staged.unlink(missing_ok=True)


def checkpoint():
    base = Path(os.environ.get("LOCALAPPDATA", Path.home())) / "SweatCaster" / "app"
    return next((path for path in sorted(base.glob("fadedai-checkpoint-*"), reverse=True)
                 if (path / "Start-FadedAI.bat").is_file() and (path / "sweatcaster").is_dir()), None)


class Backend:
    def __init__(self, root, origin=BACKEND):
        self.root = root
        url = urlsplit(origin)
        if url.scheme != "http" or url.hostname != "127.0.0.1" or not url.port or url.path or url.query or url.fragment:
            raise ValueError("Desktop backend must use IPv4 loopback.")
        self.origin = origin
        self.opener = build_opener(ProxyHandler({}), NoRedirect())

    @property
    def config_path(self):
        custom = os.environ.get("SWEATCASTER_CONFIG", "")
        return Path(custom).resolve() if custom else (self.root / "sweatcaster.toml" if self.root else None)

    def config(self):
        path = self.config_path
        if not path or not path.is_file():
            return {}
        try:
            return tomllib.loads(path.read_text(encoding="utf-8-sig"))
        except (OSError, ValueError):
            return {}

    @property
    def output(self):
        value = os.environ.get("SWEATCASTER_OUTPUT_ROOT") or self.config().get("output_root") or "out"
        path = Path(str(value)).expanduser()
        return (path if path.is_absolute() else (self.root or Path.home()) / path).resolve()

    def token(self):
        token = os.environ.get("SWEATCASTER_TOKEN", "").strip()
        if not token:
            try:
                token = (self.output / "PAIRING_TOKEN.txt").read_text(encoding="utf-8").splitlines()[0].strip()
            except (OSError, IndexError, UnicodeError):
                raise DesktopError("FadedAI fandt ingen lokal parring. Start PC-tjenesten, og prøv igen.") from None
        if not 8 <= len(token) <= 1024 or not token.isascii() or not token.isprintable():
            raise DesktopError("PC-tjenestens lokale parring kunne ikke læses.")
        return token

    def request(self, path, *, method="GET", body=None, raw=None, content_type=None, limit=1_000_000,
                timeout=5, authenticate=True, bytes_only=False):
        if not path.startswith("/api/") or path.startswith("//") or "\\" in path:
            raise ValueError("Expected a FadedAI route.")
        headers = {"Accept": "*/*"}
        token = self.token() if authenticate else None
        if token:
            headers["Authorization"] = "Bearer " + token
        if body is not None:
            raw = json.dumps(body, ensure_ascii=False).encode("utf-8")
            content_type = "application/json"
        if content_type:
            headers["Content-Type"] = content_type
        try:
            with self.opener.open(Request(self.origin + path, data=raw, headers=headers, method=method),
                                  timeout=timeout) as response:
                data = response.read(limit + 1)
                mime = response.headers.get_content_type()
        except HTTPError as exc:
            try:
                payload = json.loads(exc.read(24_000))
                error = payload.get("error")
                detail = (error.get("message") if isinstance(error, dict) else None) or payload.get("message")
            except (ValueError, AttributeError):
                detail = None
            finally:
                exc.close()
            if not isinstance(detail, str) or not detail.strip():
                detail = f"PC-tjenesten svarede med fejl {exc.code}."
            raise DesktopError((detail.replace(token, "[skjult]") if token else detail)[:380], exc.code) from None
        except (URLError, OSError):
            raise DesktopConnectionError("PC-tjenesten kunne ikke svare. Tjek motorens status, og prøv igen.", 503) from None
        if len(data) > limit:
            raise DesktopError("Svaret overskred størrelsesgrænsen.", 413)
        if bytes_only:
            return data, mime
        try:
            result = json.loads(data)
        except (UnicodeError, ValueError):
            raise DesktopError("PC-tjenesten returnerede et ukendt format.", 502) from None
        if not isinstance(result, dict):
            raise DesktopError("PC-tjenesten returnerede et uventet svar.", 502)
        return result

    def healthy(self, *, paired=False):
        try:
            if paired:
                return isinstance(self.request("/api/v1/capabilities", timeout=2), dict)
            return self.request("/api/v1/health", authenticate=False, timeout=1).get("status") == "ok"
        except DesktopError:
            return False


class DesktopReleases:
    def __init__(self, release=None):
        self.release = release or Path(__file__).resolve().parents[1]

    @property
    def pointer(self):
        home = self.release.parent
        return home.parent / "current-release.json" if home.name == "releases" else None

    def previous(self):
        if self.pointer is None:
            return None
        try:
            row = json.loads(self.pointer.read_text(encoding="utf-8-sig"))
            previous = row.get("previous")
            if (row.get("current") == self.release.name and isinstance(previous, str)
                    and re.fullmatch(r"[A-F0-9]{20}", previous)
                    and previous != self.release.name
                    and (self.release.parent / previous / "start_fadedai_desktop.pyw").is_file()):
                return previous
        except (OSError, ValueError, AttributeError):
            pass
        return None

    def restore(self):
        previous = self.previous()
        if not previous:
            raise DesktopError("Der er endnu ingen tidligere Windows-app at gendanne.")
        try:
            row = json.loads(self.pointer.read_text(encoding="utf-8-sig"))
        except (OSError, ValueError):
            raise DesktopError("Windows kunne ikke læse den aktive version.") from None
        data = json.dumps(dict(row, current=previous, previous=self.release.name)).encode()
        atomic_write(self.pointer, data)
        return {"state": "rolledBack", "detail": "Den tidligere Windows-app er valgt. Åbn FadedAI på PC fra skrivebordet igen."}


class Supervisor:
    """Starts the existing bridge without binding any new LAN service."""

    def __init__(self, backend, state_dir, launch=None, startup_timeout=240, releases=None, check_idle=None):
        self.backend = backend
        self.state_dir = state_dir
        self.launch = launch or self._launch
        self.startup_timeout = startup_timeout
        self.releases = releases or DesktopReleases()
        self.check_idle = check_idle or (lambda: None)
        self.lock = Lock()
        self.state = {"state": "idle", "detail": "Klar til at starte PC-tjenesten."}

    def status(self):
        with self.lock:
            return dict(self.state, canRollback=bool(self.releases.previous()))

    def _set(self, state, detail):
        with self.lock:
            self.state = {"state": state, "detail": detail}

    def _launch(self):
        # Run the pinned filename in its own directory. No user/AI strings enter cmd.
        with (self.state_dir / "startup.log").open("wb") as stream:
            return subprocess.Popen(
                ["cmd.exe", "/d", "/c", "Start-FadedAI.bat"],
                cwd=self.backend.root, stdin=subprocess.DEVNULL, stdout=stream, stderr=subprocess.STDOUT,
                creationflags=HIDDEN,
            )

    def start(self, action):
        if not isinstance(action, str) or action not in {"start", "stop", "repair", "rollback"}:
            raise DesktopError("Vælg Tænd, Sluk, Reparér eller Rul tilbage.", 422)
        with self.lock:
            if self.state["state"] in {"starting", "repairing", "stopping"}:
                return dict(self.state, canRollback=bool(self.releases.previous()))
            if action == "rollback":
                self.state = self.releases.restore()
                return dict(self.state, canRollback=False)
            states = {"start": "starting", "repair": "repairing", "stop": "stopping"}
            self.state = {"state": states[action], "detail": (
                "Kontrollerer kørende opgaver, før PC-tjenesten stoppes." if action == "stop"
                else "Tjekker den eksisterende FadedAI-installation."
            )}
        Thread(target=self._stop if action == "stop" else self._run, name="fadedai-windows-launcher", daemon=True).start()
        return self.status()

    def _stop(self):
        from sweatcaster.desktop_power import stop_backend

        try:
            stop_backend(self.backend, self.check_idle)
            self._set("stopped", "FadedAI er slukket. Tænd igen for at bruge PC’en fra iPhone.")
        except DesktopError as exc:
            self._set("failed", str(exc))
        except (OSError, ValueError):
            self._set("failed", "Windows kunne ikke standse den verificerede PC-tjeneste.")

    def _run(self):
        try:
            if self.backend.healthy(paired=True):
                self._set("ready", "PC-tjenesten svarer og den lokale parring virker.")
                return
            if self.backend.healthy():
                raise DesktopError("PC-tjenesten svarer, men parringen passer ikke. Kontrollér opsætningen.")
            if not self.backend.root or not (self.backend.root / "Start-FadedAI.bat").is_file():
                raise DesktopError("Den eksisterende FadedAI-installation blev ikke fundet.")
            self.state_dir.mkdir(parents=True, exist_ok=True)
            child = self.launch()
            end = time.monotonic() + self.startup_timeout
            while time.monotonic() < end:
                if self.backend.healthy(paired=True):
                    self._set("ready", "PC-tjenesten startede og bestod forbindelsesprøven.")
                    return
                if child.poll() is not None:
                    break
                time.sleep(2)
            raise DesktopError("PC-tjenesten blev ikke klar. Tjek strøm, genvejen og den eksisterende opsætning.")
        except (OSError, DesktopError) as exc:
            message = str(exc) if isinstance(exc, DesktopError) else "Windows kunne ikke åbne FadedAI-genvejen."
            self._set("failed", message)


def open_window(url, profile):
    browsers = (("Microsoft", "Edge", "msedge.exe"), ("BraveSoftware", "Brave-Browser", "brave.exe"),
                ("Google", "Chrome", "chrome.exe"))
    for vendor, product, filename in browsers:
        for key in ("ProgramFiles(x86)", "ProgramFiles", "LOCALAPPDATA"):
            directory = os.environ.get(key)
            path = Path(directory) / vendor / product / "Application" / filename if directory else None
            if path and path.is_file():
                subprocess.Popen([str(path), "--app=" + url, "--user-data-dir=" + str(profile),
                                  "--no-first-run", "--disable-features=Translate"], creationflags=HIDDEN,
                                 stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
                return
    webbrowser.open(url)


def valid_id(value):
    if not isinstance(value, str) or not re.fullmatch(r"[a-zA-Z0-9_-]{1,80}", value):
        raise DesktopError("Id’et er ugyldigt eller udløbet.", 422)
    return value
