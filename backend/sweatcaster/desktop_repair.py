"""Windows diagnostics and reviewable repair actions for the FadedAI desktop app."""

from __future__ import annotations

from collections import deque
from copy import deepcopy
import json
import os
from pathlib import Path
import platform
import re
import shutil
import subprocess
from threading import RLock, Thread
import time
from urllib.parse import urlsplit
from uuid import UUID, uuid4

from sweatcaster.desktop_runtime import atomic_write

_GIB = 1024 ** 3
_READY_TTL = 300
_MAX_JOBS = 20
_COMMAND_FLAGS = getattr(subprocess, "CREATE_NO_WINDOW", 0)
_REPO = re.compile(r"[A-Za-z0-9][A-Za-z0-9_-]{0,38}/[A-Za-z0-9][A-Za-z0-9_.-]{0,99}\Z", re.ASCII)
_VERSION = re.compile(r"\d+(?:\.\d+){1,5}(?:[-+][A-Za-z0-9.]+)?\Z", re.ASCII)
_HASH = re.compile(r"[a-fA-F0-9]{64}\Z", re.ASCII)
_PACKAGE_ID = re.compile(r"[A-Za-z0-9_-]+(?:\.[A-Za-z0-9_-]+)+\Z", re.ASCII)
_PACKAGE_NAME = re.compile(r"[^\W_][\w .+()&-]{0,89}\Z")
_PACKAGE_ROW = re.compile(r"^(.+?)\s+([^\s]+\.[^\s]+)\s+(\d\S*)(?:\s.*)?$")

_PACKAGES = {
    "anomalyco/opencode": ("Anomaly.OpenCode", "OpenCode CLI", ("opencode", "open code")),
    "git-for-windows/git": ("Git.Git", "Git", ("git", "git for windows")),
    "microsoft/powertoys": ("Microsoft.PowerToys", "Microsoft PowerToys", ("powertoys", "power toys")),
    "sharex/sharex": ("ShareX.ShareX", "ShareX", ("sharex",)),
    "obsproject/obs-studio": ("OBSProject.OBSStudio", "OBS Studio", ("obs", "obs studio")),
}

_ACTIONS = {
    "openSoundSettings": ("Vælg lydindgang", "Åbner Lyd i Windows, hvor du kan vælge og afprøve en mikrofon."),
    "openMicPrivacy": ("Åbn mikrofonadgang", "Viser Windows’ tilladelser til mikrofonen."),
    "unmuteMicrophone": ("Slå mikrofonen til", "Fjerner Windows’ mute på den viste standardmikrofon til opkald."),
    "startImages": ("Start billedmotoren", "Starter din eksisterende ComfyUI og prøver at lave og åbne et testbillede."),
    "releaseImageMemory": ("Frigiv billedmotorens hukommelse", "Frigiver ubrugte ComfyUI-modeller, når køen er tom, og måler igen."),
    "retryImage": ("Prøv billedopgaven igen", "Bruger den oprindelige opskrift og kontrollerer den færdige billedfil."),
    "startSearch": ("Start websøgning", "Starter den eksisterende SearXNG-tjeneste og udfører en prøvesøgning."),
    "openStorage": ("Åbn lagerindstillinger", "Åbner Windows’ lageroverblik, hvor du kan gennemgå pladsforbruget."),
    "openTaskManager": ("Åbn Jobliste", "Viser programmer og processer i Windows’ egen Jobliste."),
    "closeApp": ("Luk programmet", "Beder det valgte vindue om at lukke normalt, så programmet kan vise Gem eller Annuller."),
    "installPackage": ("Installér program", "Henter den viste version via WinGet og tjekker installationen bagefter."),
}
ENGINE_REPAIRS = ("startImages", "releaseImageMemory", "retryImage", "startSearch")

# PC-center recommendations never choose third-party software, private job
# retries, Windows settings changes, app closures or elevated actions.
_GUIDED = {
    "startImages": ("engine", "unavailable", "Jeg åbner et lokalt prøvebillede og tjekker motoren igen."),
    "releaseImageMemory": ("memory", "low", "Jeg sammenligner ledig grafikhukommelse før og efter og tjekker grænsen på 1 GB."),
    "startSearch": ("search", "unavailable", "Jeg prøver søgningen »Python official documentation« via SearXNG og tjekker tjenesten igen. Det bruger internet."),
}


class RepairError(ValueError):
    pass


def github_repository(value: str) -> str:
    if not isinstance(value, str) or not value.strip() or len(value) > 400:
        raise RepairError("Skriv navnet på et program eller indsæt et GitHub-link.")
    value = value.strip()
    if "://" in value:
        try:
            url = urlsplit(value)
        except ValueError as exc:
            raise RepairError("GitHub-linket kunne ikke læses.") from exc
        if url.scheme != "https" or url.netloc.casefold() != "github.com" or url.query or url.fragment:
            raise RepairError("Brug et HTTPS-link direkte til projektet på github.com.")
        parts = url.path.strip("/").split("/")
        if parts[2:] not in ([], ["releases"], ["releases", "latest"]):
            raise RepairError("Brug projektets GitHub-side eller dets udgivelsesside.")
        value = "/".join(parts[:2])
    value = value.removesuffix(".git").casefold()
    for repo, (_, _, names) in _PACKAGES.items():
        if value in names:
            return repo
    if not _REPO.fullmatch(value) or value.endswith(".") or value.split("/")[1].startswith("."):
        raise RepairError("Brug et GitHub-navn som ejer/projekt eller indsæt projektets link.")
    return value


def _verified_release_url(value, repo):
    if not isinstance(value, str):
        return False
    try:
        url = urlsplit(value)
    except ValueError:
        return False
    parts = url.path.strip("/").split("/")
    return (url.scheme == "https" and url.netloc.casefold() == "github.com"
            and not url.query and not url.fragment and len(parts) == 6
            and "/".join(parts[:2]).casefold() == repo and parts[2:4] == ["releases", "download"]
            and all(part not in ("", ".", "..") and "%" not in part for part in parts[4:]))


def verified_installer(output, repo):
    # WinGet prints one selected installer from its manifest. Match its URL and
    # SHA256 values directly so this works with localised field labels.
    links = set(re.findall(r"https://[^\s\x00-\x1f]+", output))
    releases = {url for url in links if _verified_release_url(url, repo)}
    fingerprints = {value.lower() for value in re.findall(r"\b[a-fA-F0-9]{64}\b", output) if _HASH.fullmatch(value)}
    if len(releases) != 1 or len(fingerprints) != 1:
        raise RepairError("Jeg kunne ikke bekræfte en brugerinstaller med officiel GitHub-oprindelse og SHA256.")
    return {"url": releases.pop(), "sha256": fingerprints.pop()}


class GitHubPackages:
    def __init__(self, *, run=subprocess.run, architecture=None, executable=None):
        self.run = run
        self.architecture = architecture or {
            "amd64": "x64", "x86_64": "x64", "arm64": "arm64", "aarch64": "arm64", "x86": "x86",
        }.get(platform.machine().lower())
        self.executable = executable

    def _run_winget(self, command, selector, options, timeout):
        executable = self.executable or shutil.which("winget.exe")
        if not executable:
            raise RepairError("WinGet mangler. Hent App Installer fra Microsoft Store for at installere programmer her.")
        args = [executable, command, *selector, "--source", "winget",
                "--disable-interactivity", "--accept-source-agreements", *options]
        try:
            result = self.run(args, timeout=timeout, capture_output=True, encoding="utf-8", errors="replace",
                              stdin=subprocess.DEVNULL, creationflags=_COMMAND_FLAGS, check=False)
        except subprocess.TimeoutExpired as exc:
            raise RepairError("WinGet nåede ikke at svare. Tjek Jobliste eller prøv igen senere.") from exc
        except OSError as exc:
            raise RepairError("WinGet kunne ikke startes på denne Windows-konto.") from exc
        return result.returncode & 0xFFFFFFFF, result.stdout or ""

    def _winget(self, command, package, *options, timeout=20):
        return self._run_winget(command, ("--id", package, "--exact"), options, timeout)

    def _search_installers(self, query, repo):
        code, result = self._run_winget("search", ("--query", query), ("--count", "6"), 20)
        if code != 0:
            return []
        found = {}
        for line in result.splitlines():
            row = _PACKAGE_ROW.fullmatch(line.strip())
            if row is None:
                continue
            name, package, version = row.groups()
            if not _PACKAGE_ID.fullmatch(package) or not _VERSION.fullmatch(version):
                continue
            if not repo and query.casefold() not in {name.casefold(), package.casefold()}:
                continue
            found.setdefault(package, (name, version))
        verified = []
        for package, (name, version) in found.items():
            for scope in ("user", "default"):
                options = self._install_options(version, self.architecture, scope)
                code, manifest = self._winget("show", package, *options)
                if code != 0:
                    continue
                targets = {repo} if repo else {
                    match[1].casefold()
                    for match in re.finditer(r"https://github\.com/([A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+)/releases/download/", manifest, re.I)
                    if _REPO.fullmatch(match[1])
                }
                if len(targets) != 1:
                    continue
                origin = targets.pop()
                try:
                    installer = verified_installer(manifest, origin)
                except RepairError:
                    continue
                verified.append(self._candidate(origin, name, package, version, installer, scope))
                break
        return verified

    @staticmethod
    def _install_options(version, architecture, scope):
        options = ("--version", version, "--architecture", architecture)
        return options + ("--scope", "user") if scope == "user" else options

    def _candidate(self, repo, name, package, version, installer, scope="user"):
        return {"repository": repo, "name": name, "package": package, "version": version,
                "architecture": self.architecture, "scope": scope, "releaseURL": f"https://github.com/{repo}/releases",
                "installer": installer}

    def _installer(self, repo, package, scope):
        code, output = self._winget("show", package, *scope)
        if code != 0:
            raise RepairError("WinGet fandt ingen brugerinstallation til denne PC og version.")
        return verified_installer(output, repo)

    def inspect(self, value):
        if not self.architecture:
            raise RepairError("PC’ens arkitektur kunne ikke bekræftes.")
        try:
            repo = github_repository(value)
        except RepairError:
            if not isinstance(value, str) or not _PACKAGE_NAME.fullmatch(value.strip()):
                raise
            repo = None
        if repo not in _PACKAGES:
            query = repo.split("/")[1] if repo else value.strip()
            choices = self._search_installers(query, repo)
            if len(choices) == 1:
                return choices[0]
            if choices:
                options = ", ".join(candidate["package"] for candidate in choices)
                raise RepairError(f"WinGet fandt flere muligheder: {options}. Sig eller skriv det præcise pakkenavn.")
            if repo:
                raise RepairError(f"Jeg fandt ingen verificeret installation for {repo} i WinGet.")
            raise RepairError(f"Jeg fandt ingen entydig WinGet-pakke med en bekræftet GitHub-udgivelse for {query}. Prøv med projektets GitHub-link.")
        package, name, _ = _PACKAGES[repo]
        code, output = self._winget("show", package, "--versions")
        version = next((line.strip() for line in output.splitlines() if _VERSION.fullmatch(line.strip())), None)
        if code != 0 or version is None:
            raise RepairError("Den officielle WinGet-pakke kunne ikke findes lige nu.")
        installer = self._installer(repo, package, self._install_options(version, self.architecture, "user"))
        return self._candidate(repo, name, package, version, installer)

    def installed_version(self, package):
        code, output = self._winget("list", package)
        if code == 0:
            # Match both the exact package field and the actual installed version column.
            row = re.compile(r"(?m)^[^\n]*?\s" + re.escape(package) + r"\s+(\S+)(?:\s|$)")
            match = row.search(output)
            if match:
                return match.group(1)
            raise RepairError("WinGet viste ikke en version, som jeg kunne kontrollere.")
        if code == 0x8A150014:  # APPINSTALLER_CLI_ERROR_NO_APPLICATIONS_FOUND
            return None
        raise RepairError("Den nuværende installation kunne ikke kontrolleres med WinGet.")

    def apply(self, candidate, step, cancelled, begin):
        package, version = candidate["package"], candidate["version"]
        installed = self.installed_version(package)
        if installed == version:
            return {"message": f"{candidate['name']} {version} er allerede installeret og verificeret.",
                    "installedVersion": version, "verified": True}
        if installed is not None:
            raise RepairError(f"Du har allerede version {installed}. Gennemgå opdateringen i WinGet før udskiftning.")
        options = self._install_options(version, candidate["architecture"], candidate.get("scope", "user"))
        if self._installer(candidate["repository"], package, options) != candidate["installer"]:
            raise RepairError("Installationsfilen har ændret sig siden godkendelsen. Åbn forslaget igen.")
        if cancelled():
            return None
        begin()
        step(f"WinGet henter og installerer {candidate['name']} {version}.")
        code, _ = self._winget("install", package, *options, "--no-upgrade", "--accept-package-agreements", timeout=600)
        if code != 0:
            raise RepairError("WinGet kunne ikke gennemføre installationen.")
        if self.installed_version(package) != version:
            raise RepairError("Installationen er kørt, men Windows har endnu ikke bekræftet den viste version.")
        return {"message": f"{candidate['name']} {version} er installeret og blev fundet i Windows bagefter.",
                "installedVersion": version, "verified": True}


def _powershell(script: str, timeout=12) -> str:
    executable = Path(os.environ.get("SystemRoot", r"C:\Windows")) / "System32/WindowsPowerShell/v1.0/powershell.exe"
    try:
        result = subprocess.run([str(executable), "-NoProfile", "-NonInteractive", "-Command", script],
                                capture_output=True, encoding="utf-8", errors="replace", timeout=timeout,
                                creationflags=_COMMAND_FLAGS, check=True)
    except (OSError, subprocess.SubprocessError) as exc:
        raise RepairError("Windows kunne ikke udføre målingen eller handlingen.") from exc
    if len(result.stdout) > 131_072:
        raise RepairError("Windows returnerede et uventet stort svar.")
    return result.stdout.strip()


_SYSTEM_LOAD = r"""
$ErrorActionPreference = 'Stop'
$session = (Get-Process -Id $PID).SessionId
$cores = [Environment]::ProcessorCount
$first = @{}
$watch = [Diagnostics.Stopwatch]::StartNew()
Get-Process | Where-Object { $_.Id -gt 4 -and $_.Id -ne $PID } | ForEach-Object {
    try { $first[$_.Id] = @{ cpu = $_.TotalProcessorTime.TotalSeconds; name = $_.ProcessName } } catch {}
}
Start-Sleep -Milliseconds 550
$raw = @(Get-Process | Where-Object { $first.ContainsKey($_.Id) } | ForEach-Object {
    try {
        $previous = $first[$_.Id]
        if ($_.ProcessName -eq $previous.name) {
            $load = [Math]::Round(100 * ($_.TotalProcessorTime.TotalSeconds - $previous.cpu) / $watch.Elapsed.TotalSeconds / $cores)
            [PSCustomObject]@{ id = $_.Id; name = $_.ProcessName; cpu = [int][Math]::Max(0,[Math]::Min(100,$load));
              memory = [long]$_.WorkingSet64; process = $_ }
        }
    } catch {}
})
$selected = @(@($raw | Sort-Object -Property cpu -Descending | Select-Object -First 5) +
    @($raw | Sort-Object -Property memory -Descending | Select-Object -First 5) | Sort-Object -Property id -Unique)
$rows = @($selected | ForEach-Object {
    $app = $_.process
    $started = $null
    $handle = 0
    try {
        if ($app.SessionId -eq $session -and $app.MainWindowHandle -ne 0) {
            $started = [string]$app.StartTime.ToFileTimeUtc()
            $handle = [long]$app.MainWindowHandle
        }
    } catch {}
    @{id=$_.id; name=$_.name; cpu=$_.cpu; memory=$_.memory; window=($handle -gt 0); started=$started; handle=$handle}
})
ConvertTo-Json -InputObject $rows -Compress
"""

_PROTECTED = {
    "applicationframehost", "brave", "chrome", "cmd", "com.docker.backend", "conhost", "docker", "docker desktop", "dwm",
    "explorer", "fadedai", "ffmpeg", "ollama", "powershell", "pwsh", "python", "pythonw", "registry",
    "msedge", "msedgewebview2", "runtimebroker", "searchhost", "securityhealthsystray", "shellexperiencehost", "startmenuexperiencehost",
    "svchost", "systemsettings", "taskmgr", "wsl", "wslhost", "windowsterminal",
}


def _process_load():
    if os.name != "nt":
        return []
    try:
        rows = json.loads(_powershell(_SYSTEM_LOAD))
    except (ValueError, RepairError):
        return []
    valid = []
    for row in rows if isinstance(rows, list) else []:
        if (not isinstance(row, dict) or not isinstance(row.get("name"), str)
                or not all(type(row.get(key)) is int for key in ("id", "cpu", "memory"))):
            continue
        name = row["name"].split("#", 1)[0].strip()[:100]
        if not name or not 0 <= row["cpu"] <= 100 or not 0 <= row["memory"] <= 2**50:
            continue
        valid.append({**row, "name": name})
    return valid[:10]


def _can_close(process):
    return (process.get("window") is True and process["id"] > 4 and process["id"] != os.getpid()
            and process["name"].casefold() not in _PROTECTED and type(process.get("handle")) is int
            and process["handle"] > 0 and bool(re.fullmatch(r"[0-9]{10,20}", str(process.get("started")))))


def _close_window(process):
    if os.name != "nt" or not _can_close(process):
        raise RepairError("Windows kunne ikke bekræfte det valgte vindue.")
    pid, started, handle = process["id"], int(process["started"]), process["handle"]
    # Only numbers from the verified Windows observation are interpolated.
    script = f"""
$ErrorActionPreference = 'Stop'
$app = Get-Process -Id {pid} -ErrorAction SilentlyContinue
if (!$app) {{ 'closed'; exit }}
if ($app.SessionId -ne (Get-Process -Id $PID).SessionId -or
    $app.StartTime.ToFileTimeUtc() -ne {started} -or [long]$app.MainWindowHandle -ne {handle}) {{
    'changed'; exit
}}
if (!$app.CloseMainWindow()) {{ 'unavailable'; exit }}
if ($app.WaitForExit(2500)) {{ 'closed' }} else {{ 'pending' }}
"""
    return _powershell(script, timeout=8)


def _resource_checks(metrics, processes):
    checks = []
    cpu = metrics.get("cpuPercent")
    if type(cpu) in (float, int):
        top = max(processes, key=lambda row: row["cpu"], default=None)
        detail = f"Processoren bruger cirka {cpu} % lige nu."
        if top and top["cpu"] >= 15:
            detail += f" {top['name']} blev målt til cirka {top['cpu']} %."
        checks.append({"id": "cpu", "title": "Processor", "state": "warning" if cpu >= 80 else "ready",
                       "detail": detail})
    used, total = metrics.get("memoryUsed"), metrics.get("memoryTotal")
    if type(used) is int and type(total) is int and 0 <= used <= total and total > 0:
        top = max(processes, key=lambda row: row["memory"], default=None)
        detail = f"{(total - used) / _GIB:.1f} GB RAM fri af {total / _GIB:.1f} GB."
        if top and top["memory"] >= _GIB:
            detail += f" {top['name']} har cirka {top['memory'] / _GIB:.1f} GB i RAM inklusive delt hukommelse."
        checks.append({"id": "ram", "title": "Arbejdshukommelse", "state": "warning" if used / total >= .9 else "ready",
                       "detail": detail})
    drives = metrics.get("drives", [])
    for index, drive in enumerate(drives):
        checks.append({"id": f"disk-{index}", "title": f"Lagerplads på {drive['name']}",
                       "state": "warning" if drive["free"] < 10 * _GIB else "ready",
                       "detail": f"{drive['free'] / _GIB:.1f} GB ledig af {drive['total'] / _GIB:.1f} GB."})
    for gpu in metrics.get("gpus", [])[:4]:
        gpu_used, gpu_total = gpu.get("usedMiB"), gpu.get("totalMiB")
        if type(gpu_used) is int and type(gpu_total) is int and 0 <= gpu_used <= gpu_total:
            free = (gpu_total - gpu_used) / 1024
            checks.append({"id": "gpu-" + gpu["id"], "title": gpu["name"],
                           "state": "warning" if free < 1 else "ready",
                           "detail": f"{free:.1f} GB grafikhukommelse ledig."})
    return checks


class DesktopRepair:
    def __init__(self, root, *, is_idle=None, settings=None, packages=None, control=None, metrics=None,
                 process_load=None, clock=time.monotonic, launch=None, image_test=None, image_repair=None,
                 history_path=None):
        self.root = Path(root).resolve()
        self.settings = settings
        self.control = control
        self.image_repair = image_repair
        self.image_test = image_test
        self.is_idle = is_idle or (lambda: True)
        self.packages = packages or GitHubPackages()
        self.metrics = metrics or self._read_metrics
        self.process_load = process_load or _process_load
        self.clock = clock
        self.launch = launch or (lambda operation: Thread(target=operation, daemon=True, name="fadedai-windows-repair").start())
        self._lock = RLock()
        self._proposals = {}
        self._jobs = {}
        self._job_order = deque()
        self._active = None
        self._history_path = history_path
        self._engine_results = {}
        if history_path is not None:
            try:
                if history_path.stat().st_size <= 4096:
                    prior = json.loads(history_path.read_bytes())
                    if isinstance(prior, dict):
                        self._engine_results = {name: values[-5:] for name, values in prior.items()
                                                if name in ENGINE_REPAIRS and isinstance(values, list)
                                                and all(type(value) is bool for value in values)}
            except (OSError, ValueError):
                pass

    def recommended_engine_repair(self, actions):
        applicable = [action for action in actions if action["id"] in ENGINE_REPAIRS]
        if not applicable:
            return None, ""
        with self._lock:
            def last_result(action):
                results = self._engine_results.get(action["id"])
                return results[-1] if results else None

            # Keep prerequisite engine starts ahead of a retry or memory adjustment.
            if any(row["id"] == "startImages" for row in applicable):
                applicable = [row for row in applicable if row["id"] not in {"retryImage", "releaseImageMemory"}]
            row = max(applicable, key=lambda item: {True: 2, None: 1, False: 0}[last_result(item)])
            reason = {True: "Sidst bestod denne rettelse efterkontrollen på din PC.",
                      False: "Sidste forsøg lykkedes ikke. Se diagnosen, før du prøver igen.",
                      None: ""}[last_result(row)]
        return row, reason

    def guided_repair(self, report):
        """Pick one currently justified, reversible engine intervention."""
        checks = {row["id"]: row for row in report.get("checks", []) if row.get("id")}
        options = []
        for option in report.get("actions", []):
            action = option.get("id")
            if action not in _GUIDED or option.get("target") is not None:
                continue
            check, required, verification = _GUIDED[action]
            observation = checks.get(check, {})
            if observation.get("state") != required:
                continue
            if action != "startSearch" and checks.get("queue", {}).get("state") == "busy":
                continue
            if action == "releaseImageMemory" and checks.get("queue", {}).get("state") != "ready":
                continue
            options.append({**self._action(action), "observation": observation.get("detail", ""),
                            "check": check, "beforeState": required, "verification": verification})
        selected, why = self.recommended_engine_repair(options)
        return {**selected, "history": why} if selected else None

    def review_guided(self, action):
        match = self.guided_repair(self.diagnose())
        if not match or match["id"] != action:
            raise RepairError("Målingen er ændret. Tjek PC’en igen, før du vælger en rettelse.")
        return self.propose(action, guided=True)

    def decline_guided(self, key):
        with self._lock:
            proposal = self._proposals.get(key) if isinstance(key, str) else None
            if not proposal or not proposal[1].get("guided"):
                raise RepairError("Forslaget er udløbet eller allerede behandlet.")
            self._proposals.pop(key)

    def _image_control(self):
        if self.control is None:
            from sweatcaster.pc_image_engine import ComfyControl
            self.control = ComfyControl()
        return self.control

    def _idle(self):
        try:
            if not self.is_idle():
                return False
            if self.settings is not None:
                from sweatcaster.pc_image_engine import model_busy
                return not model_busy(self.settings)
            return True
        except (ImportError, OSError, RuntimeError):
            return False

    def _read_metrics(self):
        from sweatcaster.pc_metrics import read_metrics

        output = Path(self.settings.output_root) if self.settings is not None else self.root
        metrics = read_metrics(output)
        drives = {}
        candidates = [output, self.root]
        if os.name == "nt":
            candidates.append(Path(os.environ.get("SystemDrive", "C:") + "/"))
        for path in candidates:
            try:
                anchor = path.resolve().anchor
                usage = shutil.disk_usage(anchor)
            except OSError:
                continue
            drives.setdefault(anchor, {"name": anchor.rstrip("/\\"), "free": usage.free, "total": usage.total})
        metrics["drives"] = list(drives.values())
        return metrics

    @staticmethod
    def _action(action, target=None, *, title=None, detail=None):
        default_title, default_detail = _ACTIONS[action]
        value = {"id": action, "title": title or default_title, "detail": detail or default_detail}
        if target is not None:
            value["target"] = target
        return value

    def _image_diagnosis(self):
        from sweatcaster.desktop_runtime import DesktopError
        from sweatcaster.pc_image_engine import diagnosis
        if self.image_repair is not None:
            try:
                return self.image_repair("inspect", None)
            except DesktopError:
                pass  # The independent desktop shell can diagnose ComfyUI without the FadedAI HTTP service.
        return diagnosis(self._image_control())

    def diagnose(self):
        from sweatcaster.pc_metrics import web_setup

        try:
            resources = self.metrics()
        except (OSError, ValueError):
            resources = {}
        processes = self.process_load()
        checks = _resource_checks(resources, processes)
        actions = []
        images = self._image_diagnosis()
        checks.extend(images["checks"])
        idle = self._idle()
        if idle:
            remap = {"start": "startImages", "releaseMemory": "releaseImageMemory"}
            actions.extend(self._action(remap[action["id"]]) for action in images["actions"] if action["id"] in remap)
            for record in images.get("failedJobs", [])[:3]:
                job_id = record.get("id")
                if isinstance(job_id, str):
                    actions.append(self._action("retryImage", job_id))
        search = web_setup()
        checks.append({"id": "search", "title": "Websøgning", "state": "ready" if search == "responding" else "unavailable",
                       "detail": "SearXNG svarer på PC’en." if search == "responding" else "SearXNG svarede ikke ved kontrollen."})
        if idle and search != "responding":
            actions.append(self._action("startSearch"))
        if os.name == "nt":
            actions.append(self._action("openTaskManager"))
            if any(row["id"].startswith("disk-") and row["state"] == "warning" for row in checks):
                actions.append(self._action("openStorage"))
            if idle:
                busy_apps = [row for row in processes if _can_close(row) and (row["cpu"] >= 25 or row["memory"] >= 2 * _GIB)]
                actions.extend(self._action("closeApp", row["id"], title=f"Luk {row['name']} normalt",
                                             detail=f"Målt til {row['cpu']} % CPU og {row['memory'] / _GIB:.1f} GB RAM. "
                                                    "Programmet kan spørge, om du vil gemme.")
                               for row in busy_apps[:3])
        warnings = [row["title"] for row in checks if row["state"] in ("low", "warning", "unavailable", "missing", "failed")]
        summary = "Jeg fandt forhold at tjekke ved " + ", ".join(warnings[:5]) + "." if warnings else "De tilgængelige kontroller ser normale ud lige nu."
        return {"summary": summary, "checks": checks, "actions": actions,
                "resources": {**resources, "processes": [{key: row[key] for key in ("id", "name", "cpu", "memory")} for row in processes]}}

    def propose(self, action, target=None, *, guided=False):
        if not isinstance(action, str) or action not in _ACTIONS:
            raise RepairError("Vælg en af de viste rettelser.")
        proposal = self._action(action, target)
        if guided:
            if action not in _GUIDED or target is not None:
                raise RepairError("Vælg en målt motorfejl.")
            check, required, verification = _GUIDED[action]
            proposal.update(guided=True, check=check, beforeState=required, verification=verification,
                            detail=proposal["detail"] + " " + verification + " Godkendelsen gælder kun dette forsøg.")
        if action == "installPackage":
            candidate = self.packages.inspect(target)
            scope = ("Installeres til din Windows-bruger." if candidate.get("scope", "user") == "user"
                     else "Windows kan bede dig om administratorgodkendelse.")
            proposal.update(candidate=candidate, title=f"Installér {candidate['name']} {candidate['version']}",
                            detail=f"Hentes fra {candidate['repository']} på GitHub via WinGet "
                                   f"({candidate['package']}). {scope}")
        elif action == "closeApp":
            if type(target) is not int:
                raise RepairError("Vælg et konkret program fra målingen.")
            process = next((row for row in self.process_load() if row["id"] == target and _can_close(row)), None)
            if process is None:
                raise RepairError("Det valgte program har ikke længere et almindeligt vindue, der kan lukkes.")
            proposal.update(process=process, title=f"Luk {process['name']} normalt",
                            detail="Windows beder programmet om at lukke. Du kan vælge Gem eller Annuller, hvis programmet spørger.")
        elif action == "unmuteMicrophone":
            from sweatcaster import desktop_microphone
            current = desktop_microphone.inspect()
            if target is not None or not current["id"] or current["muted"] is not True:
                raise RepairError("Standardmikrofonen er ændret eller allerede slået til. Bed om et nyt mikrofontjek.")
            proposal.update(endpoint=current["id"], detail=f"Slår {current['name'] or 'standardmikrofonen'} til i Windows og kontrollerer resultatet.")
        elif action == "retryImage":
            try:
                proposal["target"] = str(UUID(target))
            except (ValueError, TypeError, AttributeError) as exc:
                raise RepairError("Vælg en billedopgave med en gyldig opgave-ID.") from exc
            if self.image_repair is None:
                raise RepairError("Den oprindelige billedopgave kan kun genstartes fra det tilsluttede studie.")
        elif target is not None:
            raise RepairError("Denne handling bruger kun den eksisterende Windows-opsætning.")
        with self._lock:
            now = self.clock()
            self._proposals = {key: value for key, value in self._proposals.items() if value[0] > now}
            if len(self._proposals) >= _MAX_JOBS:
                raise RepairError("Der er for mange åbne reparationsforslag. Vent et øjeblik, og prøv igen.")
            proposal_id = uuid4().hex
            proposal.update(id=proposal_id, action=action, state="review", summary=proposal["title"])
            self._proposals[proposal_id] = (now + _READY_TTL, proposal)
            return self._public(proposal)

    @staticmethod
    def _public(value):
        return deepcopy({key: value[key] for key in value if key not in {"process", "cancel", "applying", "endpoint"}})

    def can_confirm(self, proposal_id):
        if not isinstance(proposal_id, str):
            return False
        with self._lock:
            proposal = self._proposals.get(proposal_id)
            return proposal is not None and proposal[0] > self.clock()

    def confirm(self, proposal_id):
        with self._lock:
            if isinstance(proposal_id, str) and proposal_id in self._jobs:
                return self._public(self._jobs[proposal_id])
            if not isinstance(proposal_id, str) or proposal_id not in self._proposals:
                raise RepairError("Forslaget findes ikke længere. Få FadedAI til at lave et nyt.")
            if self._active is not None:
                raise RepairError("En reparation kører allerede. Vent på dens resultat.")
            deadline, proposal = self._proposals.pop(proposal_id)
            if self.clock() >= deadline:
                raise RepairError("Forslaget er udløbet. Lav det igen, før du godkender.")
            job = {**proposal, "state": "working", "summary": "Kontrollerer, om rettelsen kan udføres…",
                   "steps": [], "cancel": False, "applying": False}
            self._active = proposal_id
            self._jobs[proposal_id] = job
            self._job_order.append(proposal_id)
            if len(self._job_order) > _MAX_JOBS:
                self._jobs.pop(self._job_order.popleft(), None)
        try:
            self.launch(lambda: self._execute(job))
        except RuntimeError as exc:
            with self._lock:
                self._active = None
                job.update(state="failed", summary="Rettelsen kunne ikke startes.")
            raise RepairError(job["summary"]) from exc
        return self.status(proposal_id)

    def status(self, job_id):
        with self._lock:
            if not isinstance(job_id, str) or job_id not in self._jobs:
                raise RepairError("Reparationen findes ikke længere.")
            return self._public(self._jobs[job_id])

    def stop(self, job_id):
        with self._lock:
            job = self._jobs.get(job_id) if isinstance(job_id, str) else None
            if job is None:
                raise RepairError("Reparationen findes ikke længere.")
            if job["state"] == "working":
                if job["applying"]:
                    job["summary"] = "Ændringen er sendt. Jeg venter på resultatet, så den kan kontrolleres."
                else:
                    job["cancel"] = True
                    job["summary"] = "Stop er bedt om. Ændringen bliver ikke sendt."
            return self._public(job)

    def _execute(self, job):
        action = job["action"]

        def step(detail):
            with self._lock:
                job["steps"].append(detail)
                job["summary"] = detail

        def cancelled():
            with self._lock:
                return job["cancel"]

        def begin():
            with self._lock:
                if job["cancel"]:
                    raise _Stopped()
                if action == "installPackage" and not self._idle():
                    raise _NeedsInput("En AI-opgave er startet. Vent med at installere programmet, til opgaven er færdig.")
                job["applying"] = True

        try:
            if cancelled():
                raise _Stopped()
            if action not in {"openStorage", "openTaskManager", "openSoundSettings", "openMicPrivacy", "unmuteMicrophone"} and not self._idle():
                raise _NeedsInput("Der er en AI-opgave i gang på PC’en. Prøv igen, når den er færdig.")
            if action == "installPackage":
                result = self.packages.apply(job["candidate"], step, cancelled, begin)
                if result is None:
                    raise _Stopped()
            else:
                if job.get("guided"):
                    step("Kontrollerer, at den godkendte rettelse stadig er nødvendig…")
                    current = self.guided_repair(self.diagnose())
                    if not current or current["id"] != action or not self._idle():
                        raise _NeedsInput("Situationen har ændret sig. Ingen rettelse er udført. Tjek PC’en igen.")
                begin()
                result = self._repair(action, job, step)
                if job.get("guided"):
                    step("Kontrollerer den samme måling igen…")
                    try:
                        report = self.diagnose()
                        check = next((row for row in report["checks"] if row.get("id") == job["check"]), {})
                    except Exception:
                        check = {}
                    result.update(beforeState=job["beforeState"], afterState=check.get("state", "unknown"),
                                  observation=check.get("detail", "Efterkontrollen mangler."))
                    if result.get("verified") is not True or result["afterState"] != "ready":
                        result.update(state="needsInput", verified=False,
                                      message="Ændringen kunne ikke bekræftes. " + result["observation"] +
                                              " Tjek PC’en igen, før du prøver mere.")
            state = result.get("state", "ready")
            with self._lock:
                job.update(state=state, summary=result["message"], result=result)
        except _Stopped:
            with self._lock:
                job.update(state="cancelled", summary="Reparationen blev stoppet, før ændringen blev sendt.")
        except _NeedsInput as exc:
            with self._lock:
                job.update(state="needsInput", summary=str(exc))
        except RepairError as exc:
            with self._lock:
                job.update(state="failed", summary=str(exc))
        except Exception as exc:
            with self._lock:
                # Existing repair APIs use curated ApiError.message, which omits private paths and logs.
                code = getattr(exc, "status_code", None)
                detail = getattr(exc, "message", "") if code in {409, 422, 503} else ""
                from sweatcaster.desktop_runtime import DesktopError
                if isinstance(exc, DesktopError):
                    code, detail = exc.status, str(exc)
                job.update(state="needsInput" if code == 409 else "failed",
                           summary=detail or "Rettelsen kunne ikke bekræftes. Se de gennemførte trin og prøv igen.")
        finally:
            with self._lock:
                if (action in ENGINE_REPAIRS and job["applying"] and
                    (job["state"] == "failed" or job.get("result", {}).get("verified") is True)):
                    recent = self._engine_results.get(action, [])[-4:]
                    self._engine_results[action] = [*recent, job["state"] == "ready"]
                    if self._history_path is not None:
                        try:
                            atomic_write(self._history_path, json.dumps(self._engine_results).encode())
                        except OSError:
                            pass
                self._active = None

    def _repair(self, action, job, step):
        if action == "unmuteMicrophone":
            from sweatcaster import desktop_microphone
            step("Kontrollerer den valgte mikrofon og læser mute-status efter ændringen…")
            try:
                ok = desktop_microphone.unmute(job["endpoint"])
            except OSError as error:
                raise _NeedsInput("Windows kunne ikke bekræfte ændringen på samme mikrofon. Kør mikrofontjekket igen.") from error
            if not ok:
                raise _NeedsInput("Mikrofonen er stadig slået fra. Tjek den fysiske mute-knap.")
            return {"message": "Windows bekræfter, at standardmikrofonen til opkald er slået til. Brug lydprøven til at høre signalet.", "verified": True}
        if action == "startImages":
            control = self._image_control()
            step("Starter den kendte ComfyUI-installation…")
            step(control.start())
            control.idle()
            step("Laver et testbillede og prøver at åbne det…")
            self._test_image()
            return {"message": "Billedmotoren er klar. Jeg har prøvet at lave og åbne et billede.", "verified": True}
        if action == "releaseImageMemory":
            control = self._image_control()
            before = self._free_vram(control.stats())
            step(control.release_memory())
            after = self._free_vram(control.stats())
            if before is None or after is None:
                return {"message": "Billedmotoren svarer efter frigivelsen. Grafikhukommelsen kunne ikke måles.",
                        "state": "needsInput", "verified": False}
            difference = after - before
            if difference <= 0:
                return {"message": f"Billedmotoren svarer. Målingen viser {after / _GIB:.1f} GB ledig, uden en målbar stigning.",
                        "state": "needsInput", "verified": False}
            return {"message": f"Billedmotoren svarer, og der er nu {difference / _GIB:.1f} GB mere ledig grafikhukommelse.",
                    "before": before, "after": after, "verified": True}
        if action == "retryImage":
            repair_id = str(uuid4())
            step("Sender den oprindelige billedopgave tilbage i køen…")
            state = self.image_repair("retryImage", job["target"], repair_id)
            previous_steps = 0
            deadline = self.clock() + 330
            while True:
                for detail in state.get("steps", [])[previous_steps:]:
                    step(detail)
                previous_steps = len(state.get("steps", []))
                if state["state"] != "working" or self.clock() >= deadline:
                    break
                time.sleep(1)
                state = self.image_repair("status", repair_id)
            if not state.get("imageAvailable"):
                result_state = "failed" if state["state"] == "failed" else "needsInput"
                return {"message": state["summary"], "state": result_state,
                        "repairID": repair_id, "verified": False}
            return {"message": state["summary"], "repairID": repair_id, "verified": True}
        if action == "startSearch":
            from sweatcaster.pc_metrics import wake_local_search
            step("Leder efter den kendte SearXNG-tjeneste…")
            searx_root = Path(os.environ.get("FADEDAI_SEARXNG_ROOT", str(self.root)))
            if not wake_local_search(searx_root):
                raise RepairError("SearXNG kunne ikke startes fra den kendte Docker-opsætning.")
            step("Tjekker, om SearXNG kan gennemføre en søgning…")
            self._test_search()
            return {"message": "Websøgning virker. SearXNG svarede med et gyldigt søgeresultat.", "verified": True}
        if action == "closeApp":
            before = self.metrics().get("cpuPercent")
            outcome = _close_window(job["process"])
            if outcome == "closed":
                after = self.metrics().get("cpuPercent")
                app = job["process"]["name"]
                message = f"Windows bekræfter, at {app} er lukket."
                if type(before) in (int, float) and type(after) in (int, float):
                    message += f" CPU blev målt til {before} % før og {after} % efter."
                return {"message": message, "before": before, "after": after, "verified": True}
            if outcome == "pending":
                raise _NeedsInput("Programmet har stadig åbent. Tjek vinduet for Gem eller Annuller.")
            raise _NeedsInput("Vinduet har ændret sig, eller Windows afviste at lukke det. Mål igen.")
        if os.name != "nt":
            raise RepairError("Denne handling er kun tilgængelig på Windows.")
        if action == "openTaskManager":
            executable = Path(os.environ.get("SystemRoot", r"C:\Windows")) / "System32/taskmgr.exe"
            subprocess.Popen([str(executable)], stdin=subprocess.DEVNULL)
            return {"message": "Windows har modtaget anmodningen om at åbne Jobliste.", "state": "needsInput", "verified": False}
        pages = {"openStorage": ("storagesense", "lagerindstillinger"),
                 "openSoundSettings": ("sound", "lydindstillinger"),
                 "openMicPrivacy": ("privacy-microphone", "mikrofontilladelser")}
        uri, name = pages[action]
        os.startfile("ms-settings:" + uri)
        return {"message": f"Windows har modtaget anmodningen om at åbne {name}.", "state": "needsInput", "verified": False}

    @staticmethod
    def _free_vram(stats):
        devices = stats.get("devices")
        if not isinstance(devices, list) or not devices or not isinstance(devices[0], dict):
            return None
        value = devices[0].get("vram_free")
        return value if type(value) is int and value >= 0 else None

    def _test_image(self):
        from io import BytesIO
        from PIL import Image
        from sweatcaster.comfy import generate_png

        try:
            data = (self.image_test() if self.image_test is not None else
                    generate_png("a single blue ceramic cup on a pale neutral table, product photo", timeout=120))
            with Image.open(BytesIO(data), formats=["PNG"]) as image:
                if max(image.size) > 1024:
                    raise ValueError("unexpected test image size")
                image.verify()
            with Image.open(BytesIO(data), formats=["PNG"]) as image:
                image.load()
        except (OSError, ValueError, Image.DecompressionBombError) as exc:
            raise RepairError("Billedmotoren startede, men den kunne ikke levere en læsbar prøve.") from exc

    @staticmethod
    def _test_search():
        from sweatcaster.searxng_search import SearXNGError, search_web
        try:
            result = search_web("Python official documentation")
        except SearXNGError as exc:
            raise RepairError("SearXNG er startet, men en prøvesøgning kunne ikke bekræftes.") from exc
        if not result:
            raise RepairError("SearXNG svarede, men prøvesøgningen gav ingen resultater.")

    def microphone_help(self, text):
        if not isinstance(text, str) or not re.search(
                r"\b(mikrofon\w*|microphone\w*|mic|headset\w*)\b|\bdiscord\b.*(?:lyd|hør|høre|hear|sound|stemme|tale)", text, re.I):
            return None
        # Leave installation, media production and calendar requests to their normal handlers.
        if re.search(r"\b(installer|installér|installere|research|påmind|mind mig|kalender)\b", text, re.I):
            return None
        from sweatcaster import desktop_microphone
        current = desktop_microphone.inspect()
        muted = current["muted"]
        checks = [{"title": "Windows’ mikrofon til opkald", "detail": current["name"] or (
            "Fundet" if current["id"] else "Kunne ikke identificeres. Vælg en lydindgang i Windows.")}]
        actions = []
        if muted is not None:
            checks.append({"title": "Mikrofonstatus", "detail": "Lydløs (mute)" if muted else "Mikrofonen er slået til"})
        if muted:
            actions.append(self._action("unmuteMicrophone"))
        if current["blocked"]:
            checks.append({"title": "Mikrofonadgang", "detail": "Windows har en blokering af mikrofonadgangen."})
        actions.extend(self._action(name) for name in ("openSoundSettings", "openMicPrivacy"))
        reply = "Tal et par sekunder i den lokale lydprøve, og lyt til optagelsen."
        if "discord" in text.casefold():
            reply += (" Vælg derefter samme mikrofon i Discord under Brugerindstillinger → Stemme og video → "
                      "Inputenhed. Discord har sin egen mikrofontest, hvor du kan bekræfte lyden i opkaldet.")
        return {"reply": reply, "checks": checks, "actions": actions, "microphoneCheck": True}

    def conversation(self, text):
        if not isinstance(text, str) or not 1 <= len(text.strip()) <= 1600:
            raise RepairError("Fortæl kort, hvad der er galt, eller hvilket program du vil installere.")
        sentence = text.strip().casefold()
        if re.search(r"\b(installer|installér|installere|hent)\b", sentence):
            github = re.search(r"https://github\.com/[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+(?:/releases(?:/latest)?)?", sentence)
            repo = _REPO.fullmatch(sentence.split()[-1].strip(".,!?"))
            target = github[0].rstrip(".") if github else repo[0] if repo else None
            if target is None:
                for key, (_, _, aliases) in _PACKAGES.items():
                    if any(re.search(r"(?<!\w)" + re.escape(alias) + r"(?!\w)", sentence) for alias in aliases):
                        target = key
                        break
            if target is None:
                phrase = re.search(r"\b(?:installer|installér|installere|hent)\s+(?:lige\s+|programmet\s+)?(.+?)(?:\s+for mig)?[.!?]*$", text.strip(), re.I)
                if phrase and _PACKAGE_NAME.fullmatch(phrase[1].strip()):
                    target = phrase[1].strip()
                else:
                    return {"summary": "Sig eller skriv navnet på programmet, eller indsæt linket til projektet på GitHub."}
            try:
                proposal = self.propose("installPackage", target)
            except RepairError as exc:
                try:
                    repo = github_repository(target)
                except RepairError:
                    return {"summary": str(exc)}
                return {"summary": str(exc), "officialURL": f"https://github.com/{repo}/releases"}
            return {"summary": f"Jeg fandt {proposal['title'].removeprefix('Installér ')}. Se udgivelsen og godkend, hvis jeg skal installere den.",
                    "proposal": proposal}
        report = self.diagnose()
        proposed = None
        if any(word in sentence for word in ("billed", "comfy")):
            proposed = next((action for action in report["actions"] if action["id"] in
                             ("retryImage", "startImages", "releaseImageMemory")), None)
        elif any(word in sentence for word in ("searx", "websøg", "internetsøg")):
            proposed = next((action for action in report["actions"] if action["id"] == "startSearch"), None)
        elif any(word in sentence for word in ("langsom", "hakker", "sløv", "tung")):
            proposed = next((action for action in report["actions"] if action["id"] in ("closeApp", "openStorage")), None)
        reply = {"summary": report["summary"], "diagnosis": report}
        if proposed is not None:
            proposal = self.propose(proposed["id"], proposed.get("target"))
            reply["summary"] += " Jeg foreslår: " + proposal["title"] + "."
            reply["proposal"] = proposal
        return reply


class _Stopped(Exception):
    pass


class _NeedsInput(RepairError):
    pass
