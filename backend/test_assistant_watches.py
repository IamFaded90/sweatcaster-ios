from types import SimpleNamespace
from uuid import uuid4
import pytest
from fastapi import FastAPI, HTTPException
from fastapi.testclient import TestClient
from sweatcaster.assistant_watches import AssistantWatches, WatchError, public_target, register_assistant_watches, APPLE_EPOCH


def record(kind="website", target="https://example.com/news"):
    return dict(id=str(uuid4()), owner=str(uuid4()), kind=kind, target=target, enabled=True)


def test_late_recovery_never_restarts_paused_or_removed_watch(tmp_path):
    service = AssistantWatches(tmp_path, None)
    watch = record()
    recovery = dict(watch, createOnly=True)
    service.put(watch["id"], recovery)
    service.put(watch["id"], dict(watch, enabled=False))
    service.put(watch["id"], recovery)
    assert not service.snapshot()["watches"][0]["enabled"]
    service.remove(watch["id"])
    with pytest.raises(WatchError):
        service.put(watch["id"], recovery)
    assert not service.snapshot()["watches"]


def test_baseline_change_restart_and_failed_fetch(tmp_path):
    now, content = [1800000000.0], ["first"]
    service = AssistantWatches(tmp_path, None, fetch=lambda _: content[0], clock=lambda: now[0])
    watch = record()
    service.put(watch["id"], watch)
    service.work_once()
    assert service.snapshot()["events"] == []
    now[0] += 901
    content[0] = ""  # Failed read must not poison the baseline.
    service.work_once()
    now[0] += 901
    content[0] = "second"
    service.work_once()
    event = service.snapshot()["events"][0]
    assert event["owner"] == watch["owner"] and event["created"] == now[0] - APPLE_EPOCH
    service.put(watch["id"], watch)  # Interrupted request retry is idempotent.
    now[0] += 901
    service.work_once()
    assert len(service.snapshot()["events"]) == 1
    reopened = AssistantWatches(tmp_path, None)
    assert reopened.snapshot()["events"] == [event]
    assert len(reopened.snapshot()["watches"]) == 1


def test_pause_or_removal_during_read_discards_result(tmp_path):
    watch = record()
    def fetch(_):
        service.put(watch["id"], {**watch, "enabled": False})
        return "changed"
    service = AssistantWatches(tmp_path, None, fetch=fetch)
    service.put(watch["id"], watch)
    service.work_once()
    assert not service.snapshot()["watches"][0]["enabled"]
    assert service.snapshot()["watches"][0]["checked"] is None
    assert not service.snapshot()["events"]
    service.remove(watch["id"])
    service.remove(watch["id"])
    assert not service.snapshot()["watches"]
    with pytest.raises(WatchError):
        service.put(watch["id"], watch)  # A late retry must not resurrect a removed watch.


def test_completed_song_checked_once_and_stale_sync_cannot_restart(tmp_path):
    inspected = []
    songs = SimpleNamespace(load=lambda _: {"state": "completed"}, folder=lambda _: tmp_path,
                            checked_wave=lambda path: inspected.append(path))
    service = AssistantWatches(tmp_path, songs)
    watch = record("song", str(uuid4()))
    service.put(watch["id"], watch)
    service.work_once()
    service.put(watch["id"], watch)
    service.work_once()
    assert len(inspected) == 1
    assert len(service.snapshot()["events"]) == 1
    assert not service.snapshot()["watches"][0]["enabled"]


def test_invalid_audio_is_not_announced_as_finished(tmp_path):
    def bad(_):
        raise ValueError("bad WAV")
    service = AssistantWatches(tmp_path, SimpleNamespace(load=lambda _: {"state": "completed"}, folder=lambda _: tmp_path, checked_wave=bad))
    watch = record("song", str(uuid4()))
    service.put(watch["id"], watch)
    service.work_once()
    assert not service.snapshot()["events"]
    assert service.snapshot()["watches"][0]["enabled"]


def test_targets_identity_and_route_auth(tmp_path):
    for url in ["http://example.com", "https://user:secret@example.com", "https://localhost", "https://127.0.0.1", "https://home.local.", "https://example.com:8080"]:
        with pytest.raises(WatchError):
            public_target(url)
    service = AssistantWatches(tmp_path, None)
    watch = record()
    service.put(watch["id"], watch)
    with pytest.raises(WatchError):
        service.put(watch["id"], {**watch, "owner": str(uuid4())})
    with pytest.raises(WatchError):
        service.put(watch["id"], {**watch, "target": "https://another.com"})
    app = FastAPI()
    def authorize(request, _):
        if request.headers.get("Authorization") != "Bearer test":
            raise HTTPException(401)
    register_assistant_watches(app, SimpleNamespace(output_root=tmp_path), authorize, None)
    client = TestClient(app)
    route = "/api/modules/v1/assistant-watches"
    assert client.get(route).status_code == 401
    assert client.put(route + "/" + watch["id"], json=watch).status_code == 401
    response = client.get(route, headers={"Authorization": "Bearer test"})
    assert response.status_code == 200 and response.headers["Cache-Control"] == "no-store"
    assert len(response.json()["watches"]) == 1
