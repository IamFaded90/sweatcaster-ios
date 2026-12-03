from base64 import b64encode
import json
from threading import Event, Thread
from types import SimpleNamespace
from urllib.error import HTTPError
from urllib.request import ProxyHandler, Request, build_opener

import pytest

from sweatcaster.desktop_live import DesktopLive
from sweatcaster.desktop_app import server
from sweatcaster.desktop_runtime import DesktopError
from sweatcaster.desktop_studios import WINDOW, Studios


PIXELS = b"\xff\xd8\xff" + b"test-frame-content" + b"\xff\xd9"
JPEG = b64encode(PIXELS).decode()


class Frames:
    def __init__(self):
        self.calls = []
        self.failure = None

    def request(self, route, **kwargs):
        self.calls.append((route, kwargs))
        if self.failure:
            raise self.failure
        assert route == WINDOW + "/frame"
        return {"title": "Notesblok", "jpeg": JPEG}


def test_manual_view_reads_only_the_selected_window_and_never_takes_over():
    frames = Frames()
    live = DesktopLive(frames, None)
    session = live.open({"window": "selected-window", "title": "Notesblok"})
    assert live.frame(session["id"]) == {"title": "Notesblok", "state": "watching", "summary": "",
                                         "job": None, "cancellable": False, "jpeg": JPEG}
    assert frames.calls[0][1]["body"] == {"token": "selected-window"}
    with pytest.raises(DesktopError, match="ingen Arian-opgave"):
        live.action(session["id"], "takeover")
    assert live.action(session["id"], "close")["state"] == "closed"
    with pytest.raises(DesktopError, match="udløbet"):
        live.frame(session["id"])
    assert len(frames.calls) == 1


def test_transient_capture_waits_and_closed_window_revokes_view():
    frames = Frames()
    live = DesktopLive(frames, None)
    session = live.open({"window": "selected-window"})
    frames.failure = DesktopError("Et vindue er ved at blive læst. Prøv igen.", 409)
    assert live.frame(session["id"])["state"] == "waiting"
    frames.failure = DesktopError("Vinduet er lukket eller ændret. Vælg det igen.", 409)
    assert live.frame(session["id"])["state"] == "unavailable"
    with pytest.raises(DesktopError, match="udløbet"):
        live.frame(session["id"])


def test_view_expiration_does_not_read_an_old_selected_window():
    frames = Frames()
    ticks = [10.0]
    live = DesktopLive(frames, None, clock=lambda: ticks[0])
    key = live.open({"window": "selected-window"})["id"]
    ticks[0] += 300
    with pytest.raises(DesktopError, match="udløbet"):
        live.frame(key)
    assert not frames.calls


def test_legacy_backend_uses_only_read_only_operator_observations():
    class LegacyBackend:
        def __init__(self):
            self.routes = []
            self.running = False

        def request(self, route, **kwargs):
            self.routes.append(route)
            if route == WINDOW + "/frame":
                raise DesktopError("Not Found", 404)
            if route == WINDOW + "/session":
                assert kwargs["body"] == {"token": "selected-window", "goal": ""}
                return {"job": "observation-1", "observation": {"jpeg": JPEG}}
            if route == WINDOW + "/jobs/observation-1":
                return {"running": self.running, "observation": {"jpeg": JPEG}}
            if route == WINDOW + "/refresh":
                assert kwargs["body"] == {"job": "observation-1"}
                return {"observation": {"jpeg": JPEG}}
            raise AssertionError(route)

    backend = LegacyBackend()
    live = DesktopLive(backend, None)
    key = live.open({"window": "selected-window"})["id"]
    assert live.frame(key)["jpeg"] == JPEG
    assert live.frame(key)["jpeg"] == JPEG
    backend.running = True
    assert live.frame(key)["jpeg"] == JPEG
    live.action(key, "close")
    assert backend.routes == [WINDOW + part for part in
                              ("/frame", "/session", "/jobs/observation-1", "/refresh", "/jobs/observation-1")]


def test_real_desktop_route_requires_a_local_session_before_capturing():
    frames = Frames()
    app = SimpleNamespace(live=DesktopLive(frames, None),
                          supervisor=SimpleNamespace(status=lambda: {"state": "ready"}))
    with server(app, 0) as listener:
        worker = Thread(target=listener.serve_forever)
        worker.start()
        try:
            base = f"http://127.0.0.1:{listener.server_port}"
            opener = build_opener(ProxyHandler({}))
            data = json.dumps({"window": "selected-window"}).encode()
            headers = {"Content-Type": "application/json", "Origin": base}
            target = base + "/api/desktop/live"
            with pytest.raises(HTTPError, match="403"):
                opener.open(Request(target, data=data, headers=headers), timeout=3)
            assert not app.live.views and not frames.calls
            headers["X-Faded-Session"] = listener.session
            with opener.open(Request(target, data=data, headers=headers), timeout=3) as response:
                session = json.load(response)["id"]
                assert response.status == 201
            with opener.open(Request(target + "/" + session, headers=headers), timeout=3) as response:
                assert json.load(response)["jpeg"] == JPEG
            with opener.open(Request(target + "/" + session + "/close", data=b"{}", headers=headers), timeout=3) as response:
                assert json.load(response)["state"] == "closed"
            assert not app.live.views and len(frames.calls) == 1
        finally:
            listener.shutdown()
            worker.join()


def test_takeover_cancels_the_queued_operation_before_native_input(tmp_path):
    queue = []
    frames = Frames()
    studios = Studios(frames, None, tmp_path, launch=queue.append)
    live = DesktopLive(frames, studios)
    job = studios.start_window({"window": "approved-window", "goal": "Skriv min egen tekst."})
    session = live.open({"job": job["id"]})
    state = live.frame(session["id"])
    assert state["state"] == "queued" and state["cancellable"]
    assert live.action(session["id"], "takeover")["state"] == "handedOver"
    queue[0]()
    assert studios.views()[0]["state"] == "cancelled"
    assert not frames.calls


def test_live_frame_leaves_active_operator_capture_and_stop_on_own_job(tmp_path):
    class PairedWindows:
        def __init__(self):
            self.routes = []
            self.observed = Event()
            self.stop = Event()
            self.stop_claims = 0

        def request(self, route, **kwargs):
            self.routes.append(route)
            if route == WINDOW + "/session":
                assert kwargs["body"]["token"] == "approved-window"
                return {"job": "paired-job", "running": False}
            if route == WINDOW + "/run":
                return {"running": True, "observation": {"title": "Notesblok", "jpeg": JPEG}}
            if route == WINDOW + "/jobs/paired-job":
                return {"running": not self.stop.is_set(), "state": "stopped" if self.stop.is_set() else "running"}
            if route == WINDOW + "/stop":
                assert kwargs["body"] == {"job": "paired-job"}
                self.stop_claims += 1
                self.stop.set()
                return {"running": False}
            raise AssertionError(route)

    operator = PairedWindows()
    workers = []

    def launch(work):
        worker = Thread(target=work, daemon=True)
        workers.append(worker)
        worker.start()

    def wait_for_stop(_):
        operator.observed.set()
        operator.stop.wait(2)

    studios = Studios(operator, None, tmp_path, launch=launch, sleep=wait_for_stop)
    live = DesktopLive(operator, studios)
    job = studios.start_window({"window": "approved-window", "goal": "Skriv min egen tekst."})
    key = live.open({"job": job["id"]})["id"]
    assert operator.observed.wait(1)
    state = live.frame(key)
    assert state["state"] == "working" and state["jpeg"] == JPEG
    assert live.action(key, "stop")["state"] == "cancelled"
    workers[0].join(3)
    assert not workers[0].is_alive()
    assert operator.stop_claims == 1
    assert WINDOW + "/frame" not in operator.routes
    assert live.action(key, "takeover")["state"] == "handedOver"
