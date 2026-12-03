from uuid import uuid4

import pytest

from sweatcaster.desktop_continue import DesktopContinue
from sweatcaster.desktop_repair import DesktopRepair
from sweatcaster.desktop_runtime import DesktopError
from sweatcaster.desktop_studios import Studios
from sweatcaster.desktop_tasks import DesktopTasks


def _job(kind="song", state="queued", created=120):
    return {"id": str(uuid4()), "kind": kind, "title": "Project", "state": state, "createdAt": created}


def _saved_media(root, job, extension, mime):
    key = job["id"]
    directory = root / "results" / key
    directory.mkdir(parents=True)
    name = f"FadedAI-{key[:8]}.{extension}"
    (directory / name).write_bytes(b"recorded output")
    return {"url": f"/api/desktop/media/{key}", "name": name, "mime": mime}


def test_reopen_song_retains_recipe_sources_and_result_across_restart(tmp_path):
    ref = {"id": "safe-audio", "kind": "audio", "name": "Original.m4a",
           "mime": "audio/mp4", "previewUrl": "/api/desktop/inputs/safe-audio", "bytes": 2000, "seconds": 20}
    file_source = {ref["id"]: ref}
    service = DesktopContinue(tmp_path, attachment=file_source.get)
    job = _job()
    request = {"kind": "song", "prompt": "  Refræn til house, behold vokalen.\n", "references": ["safe-audio"],
               "songMode": "remix", "seconds": 20, "lyrics": "Åh ja", "instrumental": False,
               "preserveRecordedVocal": True, "language": "da", "history": [{"content": "private text"}],
               "fake_server_path": "C:/my/folder"}
    service.record(job, request)
    result = _saved_media(tmp_path, job, "wav", "audio/wav")
    service.record(dict(job, state="ready", result=result, progress=100))
    after_restart = DesktopContinue(tmp_path, attachment=file_source.get)
    reopened = after_restart.open(job["id"])
    assert reopened["request"] == {key: value for key, value in request.items() if key not in {"history", "fake_server_path"}}
    assert reopened["attachments"] == [ref]
    assert reopened["result"] == result
    assert reopened["state"] == "ready"
    del file_source["safe-audio"]
    assert after_restart.open(job["id"])["missingReferences"] == ["safe-audio"]
    output = tmp_path / "results" / job["id"] / result["name"]
    output.unlink()
    assert after_restart.open(job["id"])["missingResult"]
    assert after_restart.open(job["id"])["result"] is None


def test_restored_or_late_jobs_keep_real_dates_and_cannot_restart_a_job(tmp_path):
    clock = [500]
    service = DesktopContinue(tmp_path, clock=lambda: clock[0])
    queued = _job(kind="image", created=400)
    service.record(queued, {"prompt": "Atlas"})
    service.record(dict(queued, state="working", progress=20))
    clock[0] = 900
    legacy = _job(kind="video", state="ready", created=70)
    result = _saved_media(tmp_path, legacy, "mp4", "video/mp4")
    service.record(dict(legacy, result=result), restored=True)
    after_restart = DesktopContinue(tmp_path, clock=lambda: clock[0])
    assert after_restart.listing(limit=1)["more"]
    restored = after_restart.listing(limit=1)["projects"][0]
    assert restored["id"] == queued["id"]
    assert restored["state"] == "interrupted"
    assert restored["progress"] is None
    assert restored["request"]["prompt"] == "Atlas"
    assert after_restart.open(legacy["id"])["updatedAt"] == 70
    after_restart.record(queued)
    assert after_restart.open(queued["id"])["state"] == "interrupted"


def test_project_research_sources_are_durable_and_chat_does_not_open_a_store(tmp_path):
    service = DesktopContinue(tmp_path)
    service.record(dict(_job(kind="chat", state="ready"), private=True),
                   {"prompt": "private user message"})
    service.record(_job(kind="chat"), {"prompt": "chat message"})
    assert service.listing()["projects"] == []
    assert not list(tmp_path.iterdir())
    job = _job(kind="research")
    service.record(job, {"prompt": "Where can I verify this?"})
    valid_source = {"title": "Official source", "url": "https://example.test/faq"}
    service.record(dict(job, state="ready", result={"text": "Refer to [1].", "sources": [
        valid_source, {"title": "script", "url": "javascript:alert(1)"},
        {"title": "credentials", "url": "https://user:pass@example.test"},
    ]}))
    reopened = DesktopContinue(tmp_path).open(job["id"])
    assert reopened["result"] == {"text": "Refer to [1].", "sources": [valid_source]}
    with pytest.raises(DesktopError, match="ikke fundet"):
        service.open("../projects")
    service.remove(job["id"])
    assert service.listing()["projects"] == []


def test_approvals_show_only_live_tokens_and_are_never_persisted(tmp_path):
    pending = {"test-token", "consumed"}
    service = DesktopContinue(tmp_path)
    for key in pending:
        service.remember_approval({"id": key, "title": "Godkend opgaven", "detail": "Brug samme kald"},
                                 alive=pending.__contains__)
    service.remember_approval({"id": "unverified", "title": "Not real"})
    assert {row["id"] for row in service.listing()["approvals"]} == pending
    pending.remove("consumed")
    assert [row["id"] for row in service.listing()["approvals"]] == ["test-token"]
    assert DesktopContinue(tmp_path).listing()["approvals"] == []
    service.forget_approval("test-token")
    assert service.listing()["approvals"] == []
    assert not list(tmp_path.iterdir())


def test_window_picker_keys_are_not_reopened_as_approval_and_confirmation_expires(tmp_path):
    class Windows:
        def windows(self):
            return {"windows": [{"id": "window-1", "title": "Notesblok"}]}

        def start_window(self, body):
            return _job(kind="window")

    clock = [12]
    tasks = DesktopTasks(None, Windows(), clock=lambda: clock[0])
    service = DesktopContinue(tmp_path)
    window = tasks.route({"message": "Tag over på min computer og skriv et notat"})
    target = window["actions"][0]["target"]
    assert not tasks.can_confirm(target)
    proposal = tasks.route({"action": "task-window", "target": target})["confirmation"]
    assert tasks.can_confirm(proposal["id"])
    service.remember_approval(proposal, tasks.can_confirm)
    assert service.approvals()[0]["id"] == proposal["id"]
    tasks.route({"confirmation": proposal["id"]})
    assert not tasks.can_confirm(proposal["id"])
    assert service.approvals() == []
    window = tasks.route({"message": "Tag over på min computer og skriv et notat"})
    proposal = tasks.route({"action": "task-window", "target": window["actions"][0]["target"]})["confirmation"]
    service.remember_approval(proposal, tasks.can_confirm)
    clock[0] += 90
    assert not tasks.can_confirm(proposal["id"])
    assert service.approvals() == []


def test_repair_approval_is_reopenable_only_until_consumed_or_expired(tmp_path):
    workers = []
    clock = [110]
    repair = DesktopRepair(tmp_path, launch=workers.append, clock=lambda: clock[0])
    service = DesktopContinue(tmp_path)
    finished = repair.propose("openStorage")
    expiring = repair.propose("openTaskManager")
    for proposal in (finished, expiring):
        service.remember_approval(proposal, repair.can_confirm)
    assert {row["id"] for row in service.approvals()} == {finished["id"], expiring["id"]}
    repair.confirm(finished["id"])
    assert not repair.can_confirm(finished["id"])
    assert [row["id"] for row in service.approvals()] == [expiring["id"]]
    clock[0] += 301
    assert not repair.can_confirm(expiring["id"])
    assert service.approvals() == []
    assert len(workers) == 1


def test_studio_captures_before_launch_and_reopens_completed_research(tmp_path):
    launched = []

    class Backend:
        def request(self, *args, **kwargs):
            return {"context": "Overview", "sources": [{"title": "Reference", "url": "https://example.test/ref"}]}

    class Models:
        def chat(self, *args, **kwargs):
            return {"text": "Prøv kilden [1]."}

    studios = Studios(Backend(), Models(), tmp_path, launch=launched.append)
    receipt = studios.submit({"kind": "research", "prompt": "Find kilder"})
    assert studios.projects.open(receipt["id"])["request"]["prompt"] == "Find kilder"
    launched.pop()()
    after_restart = Studios(Backend(), Models(), tmp_path, launch=launched.append)
    reopened = after_restart.projects.open(receipt["id"])
    assert not launched
    assert reopened["state"] == "ready"
    assert reopened["result"]["sources"][0]["url"] == "https://example.test/ref"
    after_restart.remove(receipt["id"])
    assert not after_restart.projects.listing()["projects"]


def test_unreadable_project_database_leaves_existing_studio_work_available(tmp_path):
    damaged = tmp_path / "continue.sqlite3"
    original = b"unrecognised database bytes"
    damaged.write_bytes(original)
    launched = []
    studios = Studios(None, None, tmp_path, launch=launched.append)
    receipt = studios.submit({"kind": "image", "prompt": "Et landskab"})
    assert receipt["state"] == "queued"
    assert "Opgaven fortsætter" in receipt["projectNote"]
    assert studios.projects.listing()["notice"]
    assert len(launched) == 1
    assert damaged.read_bytes() == original
