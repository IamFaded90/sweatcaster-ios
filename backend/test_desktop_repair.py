from io import BytesIO
from types import SimpleNamespace
from uuid import uuid4

from PIL import Image
import pytest

from sweatcaster import desktop_repair
from sweatcaster import desktop_microphone
from sweatcaster.desktop_repair import DesktopRepair, GitHubPackages, RepairError, github_repository, verified_installer


VERSION = "2.49.1"
REPO = "git-for-windows/git"
RELEASE = f"https://github.com/{REPO}/releases/download/v{VERSION}.windows.1/Git-{VERSION}-64-bit.exe"


def test_windows_mic_diagnostics_and_verified_unmute_require_same_endpoint(tmp_path, monkeypatch):
    repairs = service(tmp_path)
    source = {"name": "USB Headset", "id": "test-device", "muted": True, "blocked": False}
    monkeypatch.setattr(desktop_microphone, "inspect", lambda: dict(source))
    changed = []
    def unmute(endpoint):
        changed.append(endpoint)
        if source["id"] != endpoint:
            raise OSError("input changed")
        return True
    monkeypatch.setattr(desktop_microphone, "unmute", unmute)
    assert repairs.microphone_help("Installer en ny mikrofon") is None
    help = repairs.microphone_help("Ingen kan høre min mikrofon i Discord")
    assert help["microphoneCheck"] and help["checks"][0]["detail"] == "USB Headset"
    assert help["actions"][0]["id"] == "unmuteMicrophone"
    proposal = repairs.propose("unmuteMicrophone")
    assert not changed and "endpoint" not in proposal
    result = repairs.confirm(proposal["id"])
    assert result["result"]["verified"] and changed == ["test-device"]
    stale = repairs.propose("unmuteMicrophone")
    source["id"] = "other"
    assert repairs.confirm(stale["id"])["state"] == "needsInput"


def test_github_project_link_is_canonical_and_external_links_are_rejected():
    assert github_repository("https://github.com/Git-for-Windows/Git/releases/latest") == REPO
    assert github_repository("Git") == REPO
    for link in ("http://github.com/a/b", "https://github.com@outside.test/a/b", "https://github.com/a/b/releases/download/x/y"):
        with pytest.raises(RepairError):
            github_repository(link)


def test_installer_catalog_rejects_mismatched_origin_and_unverifiable_hash():
    assert verified_installer(f"URL: {RELEASE}\nSHA: {'a' * 64}", REPO) == {"url": RELEASE, "sha256": "a" * 64}
    with pytest.raises(RepairError, match="oprindelse"):
        verified_installer(f"URL: {RELEASE.replace(REPO, 'another/git')}\nSHA: {'a' * 64}", REPO)
    with pytest.raises(RepairError, match="SHA256"):
        verified_installer(f"URL: {RELEASE}\nSHA: {'a' * 63}", REPO)


def test_install_by_name_or_unlisted_github_repository_resolves_exact_release(tmp_path):
    repo = "example-team/sampleapp"
    package = "ExampleTeam.SampleApp"
    release = f"https://github.com/{repo}/releases/download/v1.2.3/setup.exe"
    commands = []

    def run(args, **_):
        commands.append(args)
        if args[1] == "search":
            output = f"Name      Id                      Version\n-----------------------------------------\nSampleApp {package} 1.2.3\n"
            return SimpleNamespace(returncode=0, stdout=output)
        assert args[1] == "show" and args[3] == package
        return SimpleNamespace(returncode=0, stdout=f"Installer URL: {release}\nInstaller SHA256: {'a' * 64}\n")

    packages = GitHubPackages(run=run, architecture="x64", executable="mock-winget")
    repairs = service(tmp_path, packages=packages)
    review = repairs.conversation("Kan du installere SampleApp for mig?")["proposal"]
    assert review["title"] == "Installér SampleApp 1.2.3"
    assert packages.inspect(f"https://github.com/{repo}")["installer"]["url"] == release
    with pytest.raises(RepairError, match="ingen verificeret"):
        packages.inspect("https://github.com/another-team/sampleapp")
    assert all(command[1] in {"search", "show"} for command in commands)


class PackageRunner:
    def __init__(self):
        self.installed = None
        self.commands = []
        self.displayed = RELEASE
        self.fingerprint = "A" * 64
        self.install_works = True

    def __call__(self, args, **kwargs):
        self.commands.append(args)
        operation = args[1]
        if operation == "show":
            output = (f"Found Git [Git.Git]\nVersion\n-------\n{VERSION}\n" if "--versions" in args else
                      f"URL: {self.displayed}\nInstaller SHA256: {self.fingerprint}\n")
            return SimpleNamespace(returncode=0, stdout=output)
        if operation == "list":
            if self.installed is None:
                # WinGet may give its 32-bit HRESULT as a signed exit code.
                return SimpleNamespace(returncode=0x8A150014 - 2**32, stdout="")
            return SimpleNamespace(returncode=0, stdout=f"Git        Git.Git   {self.installed}    winget\n")
        if operation == "install":
            if self.install_works:
                self.installed = VERSION
            return SimpleNamespace(returncode=0, stdout="")
        raise AssertionError(operation)


def service(tmp_path, **kwargs):
    defaults = {"process_load": lambda: [], "metrics": dict, "launch": lambda action: action()}
    return DesktopRepair(tmp_path, **{**defaults, **kwargs})


def test_review_does_not_install_and_confirmation_checks_exact_installed_version(tmp_path):
    run = PackageRunner()
    packages = GitHubPackages(run=run, architecture="x64", executable="mock-winget")
    repairs = service(tmp_path, packages=packages)
    answer = repairs.conversation("Installér Git")
    proposal = answer["proposal"]
    assert proposal["candidate"]["version"] == VERSION
    assert [command[1] for command in run.commands] == ["show", "show"]
    assert repairs.confirm(proposal["id"])["result"]["verified"]
    assert repairs.confirm(proposal["id"])["state"] == "ready"
    install = next(command for command in run.commands if command[1] == "install")
    assert install[2:8] == ["--id", "Git.Git", "--exact", "--source", "winget", "--disable-interactivity"]
    assert install[install.index("--version") + 1] == VERSION
    assert install[install.index("--scope") + 1] == "user"
    assert [command[1] for command in run.commands].count("install") == 1


@pytest.mark.parametrize("kind", ["changedFingerprint", "wrongInstaller", "notInstalled"])
def test_changed_package_or_unverified_result_is_never_reported_ready(tmp_path, kind):
    run = PackageRunner()
    packages = GitHubPackages(run=run, architecture="x64", executable="mock-winget")
    repairs = service(tmp_path, packages=packages)
    proposal = repairs.propose("installPackage", REPO)
    if kind == "changedFingerprint":
        run.fingerprint = "B" * 64
    elif kind == "wrongInstaller":
        run.displayed = RELEASE.replace(REPO, "another/git")
    elif kind == "notInstalled":
        run.install_works = False
    assert repairs.confirm(proposal["id"])["state"] == "failed"
    assert any(command[1] == "install" for command in run.commands) is (kind == "notInstalled")


def test_reports_expired_or_stopped_request_and_cannot_replay_it(tmp_path):
    now = [0]
    pending = []
    repair = service(tmp_path, clock=lambda: now[0], launch=pending.append)
    proposal = repair.propose("startImages")
    now[0] = 301
    with pytest.raises(RepairError, match="udløbet"):
        repair.confirm(proposal["id"])
    job = repair.confirm(repair.propose("startImages")["id"])
    assert job["state"] == "working"
    repair.stop(job["id"])
    pending.pop()()
    assert repair.status(job["id"])["state"] == "cancelled"
    assert repair.confirm(job["id"])["state"] == "cancelled"


def test_diagnostics_name_measured_bottleneck_and_recommend_without_acting(tmp_path, monkeypatch):
    cpu_task = {"id": 2123, "name": "PhotoApp", "cpu": 38, "memory": 3 * 1024**3,
                "handle": 99, "started": "111111111111111111", "window": True}
    image = lambda action, key: {"checks": [], "actions": [], "failedJobs": []}
    monkeypatch.setattr("sweatcaster.pc_metrics.web_setup", lambda: "responding")
    repair = service(tmp_path, image_repair=image, process_load=lambda: [cpu_task],
                     metrics=lambda: {"cpuPercent": 95, "memoryUsed": 15 * 1024**3, "memoryTotal": 16 * 1024**3})
    report = repair.conversation("Hvorfor er min PC langsom?")
    assert any("PhotoApp" in row["detail"] for row in report["diagnosis"]["checks"])
    assert "handle" not in report["diagnosis"]["resources"]["processes"][0]
    if desktop_repair.os.name == "nt":
        assert report["proposal"]["title"] == "Luk PhotoApp normalt"


def test_busy_pc_never_applies_a_repair(tmp_path):
    control = SimpleNamespace(start=lambda: pytest.fail("Started ComfyUI during a job"))
    repair = service(tmp_path, control=control, is_idle=lambda: False)
    assert repair.confirm(repair.propose("startImages")["id"])["state"] == "needsInput"


def test_start_is_verified_by_decoding_png_not_just_an_engine_ping(tmp_path):
    stream = BytesIO()
    Image.new("RGB", (4, 4), "blue").save(stream, "PNG")
    control = SimpleNamespace(start=lambda: "ComfyUI svarer.", idle=lambda: None)
    repair = service(tmp_path, control=control, image_test=lambda *args, **kwargs: stream.getvalue())
    job = repair.confirm(repair.propose("startImages")["id"])
    assert job["state"] == "ready"
    assert job["result"]["verified"]
    assert any("testbillede" in step for step in job["steps"])
    broken = service(tmp_path, control=control, image_test=lambda *args, **kwargs: b"PNG but not an image")
    assert broken.confirm(broken.propose("startImages")["id"])["state"] == "failed"


def test_improvement_remembers_only_checked_engine_outcomes_across_restarts(tmp_path):
    import json

    history = tmp_path / "engine-results.json"
    stream = BytesIO()
    Image.new("RGB", (4, 4), "blue").save(stream, "PNG")
    control = SimpleNamespace(start=lambda: "Klar", idle=lambda: None)
    repairs = service(tmp_path, control=control, history_path=history, image_test=lambda *a, **k: stream.getvalue())
    assert repairs.confirm(repairs.propose("startImages")["id"])["state"] == "ready"
    rows = [{"id": name} for name in ("openTaskManager", "startSearch", "retryImage", "startImages")]
    restarted = service(tmp_path, control=control, history_path=history, image_test=lambda *a, **k: b"bad")
    choice, why = restarted.recommended_engine_repair(rows)
    assert choice["id"] == "startImages" and "bestod" in why
    assert restarted.confirm(restarted.propose("startImages")["id"])["state"] == "failed"
    assert restarted.recommended_engine_repair(rows)[0]["id"] == "startSearch"
    assert "ikke" in restarted.recommended_engine_repair([rows[-1]])[1]
    busy = service(tmp_path, history_path=history, is_idle=lambda: False)
    assert busy.confirm(busy.propose("startImages")["id"])["state"] == "needsInput"
    assert json.loads(history.read_bytes()) == {"startImages": [True, False]}


def test_image_recovery_uses_existing_job_and_checks_for_image_result(tmp_path):
    original = str(uuid4())
    submitted = []
    image = lambda action, key, job: submitted.append((action, key, job)) or {
        "state": "ready", "summary": "Billedet kan åbnes.", "steps": ["Billedet er hentet."], "imageAvailable": True,
    }
    repair = service(tmp_path, image_repair=image)
    job = repair.confirm(repair.propose("retryImage", original)["id"])
    assert submitted[0][:2] == ("retryImage", original)
    assert job["result"]["repairID"] == submitted[0][2]


def guided_report(state="unavailable", action="startImages", check="engine"):
    return {"summary":"Testmåling", "checks":[{"id":check,"state":state,"detail":"Observation"}],
            "actions":[{"id":action}, {"id":"installPackage"}, {"id":"retryImage","target":"test"}]}


def test_guided_repair_uses_real_checks_and_does_not_infer_permission(tmp_path, monkeypatch):
    repair = service(tmp_path)
    assert not repair.guided_repair(guided_report(state="ready"))
    for action in ["retryImage", "installPackage", "unmuteMicrophone", "closeApp", "openTaskManager"]:
        assert not repair.guided_repair(guided_report(action=action))
        with pytest.raises(RepairError):
            repair.propose(action, guided=True)
    report = guided_report("low", "releaseImageMemory", "memory")
    assert not repair.guided_repair(report)
    report["checks"].append({"id":"queue", "state":"busy"})
    assert not repair.guided_repair(report)
    report["checks"][-1]["state"] = "ready"
    assert repair.guided_repair(report)["id"] == "releaseImageMemory"
    monkeypatch.setattr(repair,"diagnose",lambda:guided_report())
    with pytest.raises(RepairError):
        repair.review_guided("startSearch")
    proposal = repair.review_guided("startImages")
    assert proposal["guided"] and proposal["check"] == "engine" and proposal["verification"] in proposal["detail"]
    assert repair.can_confirm(proposal["id"])
    repair.decline_guided(proposal["id"])
    assert not repair.can_confirm(proposal["id"])
    with pytest.raises(RepairError):
        repair.confirm(proposal["id"])


def test_guided_repair_rechecks_before_mutation_and_never_acts_twice(tmp_path, monkeypatch):
    calls = []
    repair = service(tmp_path)
    reports = iter([guided_report(), guided_report("ready")])
    monkeypatch.setattr(repair, "diagnose", lambda:next(reports))
    monkeypatch.setattr(repair, "_repair", lambda *args:calls.append(args))
    proposal = repair.review_guided("startImages")
    result = repair.confirm(proposal["id"])
    assert result["state"] == "needsInput" and not calls
    assert repair.confirm(proposal["id"]) == result and not calls


@pytest.mark.parametrize("final,expected", [("ready","ready"), ("unavailable","needsInput"), (None,"needsInput")])
def test_guided_repair_requires_probe_and_independent_measurement(tmp_path, monkeypatch, final, expected):
    calls = []
    png = BytesIO()
    Image.new("RGB", (4, 4), "blue").save(png, "PNG")
    control = SimpleNamespace(start=lambda: calls.append("start") or "Started", idle=lambda:None)
    repair = service(tmp_path, control=control, image_test=lambda:png.getvalue())
    responses = [guided_report(), guided_report()]
    if final:
        responses.append(guided_report(final))
    monkeypatch.setattr(repair, "diagnose", lambda:responses.pop(0))
    key = repair.review_guided("startImages")["id"]
    assert not calls
    result = repair.confirm(key)
    assert result["state"] == expected and result["result"]["verified"] == (final == "ready")
    assert result["result"]["beforeState"] == "unavailable"
    assert result["result"]["afterState"] == (final or "unknown")
    assert repair.confirm(key) == result and calls == ["start"]


def test_guided_decline_removes_pending_approval_from_user_view(tmp_path, monkeypatch):
    from sweatcaster.desktop_app import Desktop
    repair = service(tmp_path)
    monkeypatch.setattr(repair, "diagnose", lambda:guided_report("unavailable", "startSearch", "search"))
    approvals = set()
    projects = SimpleNamespace(remember_approval=lambda proposal,valid: approvals.add(proposal["id"]),
                               forget_approval=approvals.discard)
    app = SimpleNamespace(repair=repair, studios=SimpleNamespace(projects=projects), can_confirm=repair.can_confirm)
    app._repair_action = lambda body: Desktop._repair_action(app,body)
    def call(body):
        return Desktop.repair_action(app, body)
    report = call({"action":"inspectDesktop"})
    assert report["recommended"]["id"] == "startSearch" and not approvals
    review = call({"action":"reviewGuided","target":"startSearch"})["confirmation"]
    assert "internet" in review["detail"] and approvals == {review["id"]}
    call({"action":"declineGuided","target":review["id"]})
    assert not approvals and not repair.can_confirm(review["id"])
