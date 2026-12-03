import base64
import io
import json
from pathlib import Path
import stat
from threading import Thread
from types import SimpleNamespace
from urllib.error import HTTPError
from urllib.request import ProxyHandler, Request, build_opener
from uuid import uuid4
import wave

import pytest

from sweatcaster.desktop_app import server
from sweatcaster.desktop_runtime import DesktopError
from sweatcaster.desktop_studios import MEDIA, Studios


PNG = base64.b64decode(
    "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAACklEQVR4nGNgAAAAAgABSK+kcQAAAABJRU5ErkJggg=="
)
MP4 = b"\x00\x00\x00\x18ftypisom" + b"\x00" * 70 + b"moov"


def wav_bytes():
    buffer = io.BytesIO()
    with wave.open(buffer, "wb") as stream:
        stream.setparams((1, 2, 8000, 0, "NONE", "not compressed"))
        stream.writeframes(b"\x00\x00")
    return buffer.getvalue()


def saved_fixture(state, kind, content, key=None):
    key = key or str(uuid4())
    extension, _ = MEDIA[kind]
    path = state / "results" / key / f"FadedAI-{key[:8]}.{extension}"
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(content)
    return key, path


class FixtureImages:
    def request(self, route, **_):
        assert route == "/api/v2/images/generate"
        return PNG, "image/png"


def test_job_history_capacity_keeps_every_created_image_after_restart(tmp_path):
    studios = Studios(FixtureImages(), None, tmp_path, launch=lambda work: work())
    jobs = [studios.submit({"kind": "image", "prompt": "Et testbillede."}) for _ in range(45)]
    assert all(job["state"] == "ready" and job["deletable"] for job in jobs)
    restored = Studios(None, None, tmp_path)
    assert {job["id"] for job in restored.views()} == {job["id"] for job in jobs}
    assert restored.media(jobs[0]["id"]) == (PNG, "image/png")


@pytest.mark.parametrize("kind,content", [("image", PNG), ("video", MP4), ("song", wav_bytes())])
def test_legacy_desktop_result_can_be_opened_and_removed_without_touching_other_files(tmp_path, kind, content):
    key, file = saved_fixture(tmp_path, kind, content)
    export = file.parent / "egen-kopi.txt"
    export.write_bytes(b"behold")
    other, other_file = saved_fixture(tmp_path, kind, content)
    studios = Studios(None, None, tmp_path)
    job = next(row for row in studios.views() if row["id"] == key)
    assert job["deletable"] and job["kind"] == kind and job["createdAt"] == file.stat().st_mtime
    assert studios.media(key) == (content, MEDIA[kind][1])
    assert studios.remove(key) == {"removed": key}
    assert studios.remove(key) == {"removed": key}
    assert not file.exists()
    assert export.read_bytes() == b"behold" and other_file.exists()
    assert [row["id"] for row in Studios(None, None, tmp_path).views()] == [other]
    with pytest.raises(DesktopError) as error:
        studios.media(key)
    assert error.value.status == 404


def test_active_job_cannot_be_removed(tmp_path):
    workers = []
    studios = Studios(FixtureImages(), None, tmp_path, launch=workers.append)
    job = studios.submit({"kind": "image", "prompt": "Test"})
    assert not job.get("deletable")
    with pytest.raises(DesktopError, match="Vent"):
        studios.remove(job["id"])
    workers[0]()
    assert studios.views()[0]["deletable"]


def test_result_library_rejects_reparse_point_folders(tmp_path, monkeypatch):
    key, file = saved_fixture(tmp_path, "video", MP4)
    studios = Studios(None, None, tmp_path)
    assert studios.views()
    lstat = Path.lstat

    def junction(path, *args, **kwargs):
        info = lstat(path, *args, **kwargs)
        if path == file.parent:
            return SimpleNamespace(st_mode=info.st_mode, st_file_attributes=stat.FILE_ATTRIBUTE_REPARSE_POINT)
        return info

    monkeypatch.setattr(Path, "lstat", junction)
    assert Studios(None, None, tmp_path).views() == []
    with pytest.raises(DesktopError, match="Resultatbiblioteket"):
        studios.remove(key)
    assert file.read_bytes() == MP4


def test_own_terminal_chat_result_can_be_removed_without_saving_a_transcript(tmp_path):
    class FixtureModel:
        def chat(self, *_args, **_kwargs):
            return {"text": "Test", "model": "qwen2.5:7b"}

    studios = Studios(None, FixtureModel(), tmp_path, launch=lambda work: work())
    job = studios.submit({"kind": "chat", "private": True, "prompt": "Svar."})
    assert job["deletable"] and job["private"]
    assert list(tmp_path.iterdir()) == []
    studios.remove(job["id"])
    assert studios.views() == []


def test_delete_endpoint_requires_session_and_explicit_confirmation(tmp_path):
    class FixtureDesktop:
        class Supervisor:
            def status(self):
                return {"state": "ready"}

        supervisor = Supervisor()

    key, file = saved_fixture(tmp_path, "image", PNG)
    desktop = FixtureDesktop()
    desktop.studios = Studios(None, None, tmp_path)
    with server(desktop, 0) as listener:
        worker = Thread(target=listener.serve_forever)
        worker.start()
        try:
            base = f"http://127.0.0.1:{listener.server_port}"
            url = f"{base}/api/desktop/jobs/{key}/remove"
            opener = build_opener(ProxyHandler({}))

            def ask(confirmed, token=None):
                headers = {"Content-Type": "application/json", "Origin": base}
                if token:
                    headers["X-Faded-Session"] = token
                return opener.open(Request(url, data=json.dumps({"confirmed": confirmed}).encode(),
                                           headers=headers), timeout=3)

            with pytest.raises(HTTPError, match="403"):
                ask(True)
            with pytest.raises(HTTPError, match="422"):
                ask("true", listener.session)
            assert file.exists()
            with ask(True, listener.session) as response:
                assert json.load(response) == {"removed": key}
            assert not file.exists()
        finally:
            listener.shutdown()
            worker.join()
