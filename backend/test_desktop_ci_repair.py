from io import BytesIO
import json
import os
import subprocess
from zipfile import ZipFile

import pytest

from sweatcaster.desktop_ci_repair import BRANCH, REMOTE, DesktopCIRepair, GitHubBuilds, git, model_edit, redact
from sweatcaster.desktop_runtime import DesktopError
from sweatcaster import desktop_opencode


OLD = "def job_succeeded(code):\n    return code != 0\n"
FILE = "tools/run_xcode.py"
NEW_COMMIT = "e" * 40


class FixtureGitHub:
    def __init__(self, base):
        self.base = base
        self.lookup = []

    def build(self, requested=None, *, commit=None):
        self.lookup.append((requested, commit))
        return {
            "id": 123456789, "number": 125 if commit is None else 126, "commit": commit or self.base,
            "status": "completed", "conclusion": "failure" if commit is None else "success",
            "failures": [{"name": "build", "steps": ["Build for iPhone"]}] if commit is None else [],
            "downloads": [],
        }

    def evidence(self, _):
        return f"Traceback: /runner/{FILE}:2: error: zero is the success exit code"


class FixtureModel:
    def chat(self, messages, *, allow_installed):
        assert allow_installed
        packet = json.loads(messages[-1]["content"])
        assert packet["file"] == FILE
        assert packet["source"] == OLD
        return {"text": json.dumps({"find": "return code != 0", "replace": "return code == 0",
                                    "reason": "Kontrollér den rigtige exitkode."})}


@pytest.fixture
def ready(tmp_path, monkeypatch):
    root = tmp_path / "source"
    root.mkdir()
    (root / "tools").mkdir()
    (root / FILE).write_text(OLD, encoding="utf-8")
    subprocess.run(["git", "init", "-q", str(root)], check=True)
    git(root, "config", "user.email", "test@example.test")
    git(root, "config", "user.name", "Fixture")
    git(root, "remote", "add", "origin", REMOTE)
    git(root, "add", "--", FILE)
    git(root, "-c", "commit.gpgsign=false", "commit", "-qm", "Fixture")
    base = git(root, "rev-parse", "HEAD").decode().strip()
    github = FixtureGitHub(base)
    repair = DesktopCIRepair(tmp_path / "state", FixtureModel(), source=root, github=github,
                             launch=lambda operation: operation(), opencode=lambda: None)
    monkeypatch.setattr(repair, "_head", lambda: base)
    return repair, github, root, base


def test_real_local_git_validation_before_review_and_exact_approval(ready, monkeypatch):
    repair, github, root, base = ready
    job = repair.start({"run": 125})
    assert job["state"] == "review"
    assert job["canPush"]
    assert job["files"] == [FILE]
    assert "+    return code == 0" in job["diff"]
    assert (root / FILE).read_text(encoding="utf-8") == OLD
    assert git(root, "rev-parse", "HEAD").decode().strip() == base
    assert not git(root, "status", "--porcelain")
    with pytest.raises(DesktopError, match="Bekræft"):
        repair.push(job["id"], {"approved": True, "revision": "stale"})
    assert job["reviewDigest"]
    published = []

    def fake_publish(revision, diff, file, *, publish=False):
        assert publish and revision == base and diff == job["diff"] and file == [FILE]
        published.append(revision)
        return NEW_COMMIT

    monkeypatch.setattr(repair, "_index", fake_publish)
    outcome = repair.push(job["id"], {"approved": True, "revision": job["reviewDigest"]})
    assert published == [base]
    assert outcome["newCommit"] == NEW_COMMIT
    assert outcome["build"]["conclusion"] == "success"
    assert not outcome["monitoring"]
    assert github.lookup[-1] == (None, NEW_COMMIT)
    with pytest.raises(DesktopError):
        repair.push(job["id"], {"approved": True, "revision": job["reviewDigest"]})


def test_stale_review_keeps_workspace_and_git_remote_untouched(ready, monkeypatch):
    repair, _, root, base = ready
    job = repair.start({})
    monkeypatch.setattr(repair, "_head", lambda: NEW_COMMIT)
    monkeypatch.setattr(repair, "_index", lambda *args, **kwargs: pytest.fail("The stale change was applied"))
    tried = repair.push(job["id"], {"approved": True, "revision": job["reviewDigest"]})
    assert tried["state"] == "failed"
    assert "flyttet" in tried["detail"]
    assert git(root, "rev-parse", "HEAD").decode().strip() == base


def test_retry_for_cancelled_build_is_stopped_and_read_only_lookup_is_supported(ready):
    repair, github, _, base = ready
    assert repair.latest(125)["branch"] == BRANCH
    assert github.lookup[-1] == (125, None)
    github.build = lambda *args, **kwargs: {"commit": base, "conclusion": "cancelled", "failures": []}
    job = repair.start({"run": 125})
    assert job["state"] == "cancelled"
    assert not job["canPush"]


def test_opencode_uses_both_cited_files_and_shows_one_review(ready, monkeypatch):
    repair, github, root, _ = ready
    other = "tools/second.py"
    (root / other).write_text(OLD, encoding="utf-8")
    git(root, "add", "--", other)
    git(root, "-c", "commit.gpgsign=false", "commit", "-qm", "Second source")
    base = github.base = git(root, "rev-parse", "HEAD").decode().strip()
    monkeypatch.setattr(repair, "_head", lambda: base)
    github.evidence = lambda _: f"{FILE}:2: error: zero means success\n{other}:2: error: zero means success"
    repair.opencode = lambda: "opencode"
    changes = [{"file": name, "find": "return code != 0", "replace": "return code == 0"} for name in (FILE, other)]

    def propose(_, program, packet):
        assert program == "opencode"
        assert [(f["file"], f["source"]) for f in packet["files"]] == [(FILE, OLD), (other, OLD)]
        return {"reason": "Nul er succes.", "changes": changes}

    monkeypatch.setattr(desktop_opencode, "propose", propose)
    job = repair.start({"engine": "opencode"})
    assert job["engine"] == "OpenCode" and job["files"] == sorted((other, FILE)), job
    assert job["state"] == "review" and job["diff"].count("return code == 0") == 2
    assert git(root, "rev-parse", "HEAD").decode().strip() == base
    for path in job["files"]:
        assert (root / path).read_text(encoding="utf-8") == OLD
    changes[1]["file"] = "tools/unrelated.py"
    rejected = repair.start({"engine": "opencode"})
    assert not rejected["canPush"] and rejected["state"] == "needsInput"


def test_requested_opencode_missing_is_explained(ready):
    repair, _, _, _ = ready
    job = repair.start({"engine": "opencode"})
    assert job["state"] == "needsInput" and "installér OpenCode" in job["detail"]


@pytest.mark.skipif(os.environ.get("FADEDAI_LOCAL_REPAIR_SMOKE") != "1", reason="Uses the installed local Ollama, OpenCode and Docker")
def test_real_local_opencode_and_frozen_docker_regression(ready, monkeypatch):
    from sweatcaster.desktop_models import DesktopModels
    repair, github, root, _ = ready
    test = "tools/test_run_xcode.py"
    (root / test).write_text(
        "import unittest\nfrom run_xcode import job_succeeded\n\n"
        "class ExitCodeTest(unittest.TestCase):\n"
        "    def test_exit_zero_is_success(self):\n"
        "        self.assertTrue(job_succeeded(0))\n"
        "        self.assertFalse(job_succeeded(1))\n", encoding="utf-8")
    git(root, "add", "--", test)
    git(root, "-c", "commit.gpgsign=false", "commit", "-qm", "Frozen regression")
    base = github.base = git(root, "rev-parse", "HEAD").decode().strip()
    monkeypatch.setattr(repair, "_head", lambda: base)
    repair.models = DesktopModels()
    repair.opencode = desktop_opencode.executable
    job = repair.start({"engine": "opencode"})
    assert job["state"] == "review", job
    assert job["files"] == [FILE] and any("Før rettelsen fejlede" in check for check in job["checks"]), job
    assert git(root, "rev-parse", "HEAD").decode().strip() == base


def test_github_run_and_altstore_artifact_are_bound_to_repo_branch_and_success(monkeypatch, tmp_path):
    builds = GitHubBuilds(tmp_path)
    base = "1" * 40
    responses = {
        "actions/runs/123456789": {"id": 123456789, "head_branch": BRANCH, "path": ".github/workflows/build.yml",
                                   "head_sha": base, "status": "completed", "run_number": 125, "conclusion": "success"},
        "actions/runs/123456789/jobs?per_page=100": {"jobs": []},
        "actions/runs/123456789/artifacts?per_page=100": {"artifacts": [
            {"id": 654, "name": "FadedAI-AltStore-memory-request", "expired": False},
            {"id": 321, "name": "FadedAI-device-candidate", "expired": False},
        ]},
    }
    monkeypatch.setattr(builds, "_get", lambda path: responses[path])
    build = builds.build("https://github.com/IamFaded90/sweatcaster-ios/actions/runs/123456789")
    assert [artifact["name"] for artifact in build["downloads"]] == ["FadedAI-AltStore-memory-request"]
    responses["actions/runs/123456789"]["conclusion"] = "failure"
    assert not builds.build(123456789)["downloads"]
    responses["actions/runs/123456789"]["head_branch"] = "main"
    with pytest.raises(DesktopError, match="konfigurerede"):
        builds.build(123456789)


def test_ambiguous_edits_and_secret_evidence_are_rejected():
    with pytest.raises(DesktopError, match="lille ændring"):
        model_edit('{"find":"return","replace":"yield","reason":"test"}', "return\nreturn\n", FILE)
    assert "ghp_abcdefghijklmnopqrstuvwxyz" not in redact("token=ghp_abcdefghijklmnopqrstuvwxyz")
    assert "fixture-secret" not in redact("::add-mask::fixture-secret")


def test_timed_out_asset_probe_uses_bounded_health_artifact_and_gives_specific_diagnosis(ready, monkeypatch):
    repair, fixture, _, base = ready
    package = BytesIO()
    with ZipFile(package, "w") as archive:
        archive.writestr("FadedAI-Assets/diagnostics/status.json",
                         '{"reason":"time_budget_exhausted","elapsed_seconds":612.9,"exit_code":124}')
        archive.writestr("FadedAI-Assets/diagnostics/exit/sample-8369.txt",
                         "Process: AssetCatalogSimulatorAgent\nCGContextDrawSVGDocumentWithOptions\n"
                         "SVGFilter::draw(CGContext*)\nCIContext(createCGImage) (in CoreImage)\n")
        archive.writestr("../sample-4.txt", "CoreImage outside selected paths")
        archive.writestr("FadedAI-Assets/diagnostics/internal.txt", "irrelevant secret")
    docs = GitHubBuilds(None)
    queries = []

    def fake_get(path, *, log=False, archive=False):
        queries.append(path)
        if log:
            return "##[error]Build command stopped: time_budget_exhausted (exit 124)."
        if archive:
            assert path == "actions/artifacts/8543/zip"
            return package.getvalue()
        return {"artifacts": [
            {"id": 8543, "name": "FadedAI-test-build-health", "expired": False, "size_in_bytes": 1000},
            {"id": 8544, "name": "FadedAI-device-candidate", "expired": False, "size_in_bytes": 1000},
        ]}

    monkeypatch.setattr(docs, "_get", fake_get)
    fixture.evidence = docs.evidence
    fixture.build = lambda *args, **kwargs: {
        "id": 123456789, "number": 125, "commit": base, "status": "in_progress", "conclusion": None,
        "failures": [{"id": 3987, "name": "test", "conclusion": "failure", "steps": ["Check asset compiler"]}],
    }
    job = repair.start({"run": 125})
    assert job["state"] == "needsInput"
    assert "SVG-filterrenderer" in job["summary"]
    assert not job["canPush"]
    assert "SVGFilter::draw" in job["evidence"]
    assert "time_budget_exhausted" in job["evidence"]
    assert "outside selected paths" not in job["evidence"]
    assert "irrelevant secret" not in job["evidence"]
    assert queries == ["actions/jobs/3987/logs", "actions/runs/123456789/artifacts?per_page=100",
                       "actions/artifacts/8543/zip"]
