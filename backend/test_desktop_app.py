from base64 import b64encode
from io import BytesIO
import json
import re
from threading import Thread
import time
from urllib.error import HTTPError
from urllib.request import ProxyHandler, Request, build_opener
import wave

import pytest

from sweatcaster.desktop_app import Desktop, server
from sweatcaster.desktop_runtime import Backend, DesktopError, DesktopReleases, Supervisor
from sweatcaster.desktop_studios import Studios, VOICES


class FixtureDesktop:
    def __init__(self):
        self.started = []
        self.supervisor = self

    def status(self):
        return {"backendOnline": True, "state": "ready"}

    def start(self, action):
        self.started.append(action)
        return {"state": "starting"}


def test_second_shortcut_click_leaves_resident_tasks_and_measurements_alone(monkeypatch, tmp_path):
    from sweatcaster import desktop_app
    with server(FixtureDesktop(), 0) as listener:
        thread = Thread(target=listener.serve_forever)
        thread.start()
        try:
            monkeypatch.setattr(desktop_app, "Desktop", lambda *a, **k: pytest.fail("Second desktop created"))
            desktop_app.main(["--port", str(listener.server_port), "--root", str(tmp_path),
                              "--state-dir", str(tmp_path), "--headless", "--attach-only"])
            assert list(tmp_path.iterdir()) == []
        finally:
            listener.shutdown()
            thread.join()


def test_desktop_mutations_require_app_session_and_local_origin():
    desktop = FixtureDesktop()
    with server(desktop, 0) as listener:
        thread = Thread(target=listener.serve_forever)
        thread.start()
        try:
            origin = f"http://127.0.0.1:{listener.server_port}"
            opener = build_opener(ProxyHandler({}))
            with opener.open(origin, timeout=4) as output:
                page = output.read().decode()
            token = re.search(r'name="faded-session" content="([a-zA-Z0-9_-]+)"', page)[1]
            body = json.dumps({"action": "repair"}).encode()
            url = origin + "/api/desktop/start"
            for headers in ({}, {"X-Faded-Session": token, "Origin": "https://example.test"},
                            {"X-Faded-Session": token, "Host": "example.test"},
                            {"X-Faded-Session": token, "Sec-Fetch-Site": "cross-site"}):
                with pytest.raises(HTTPError, match="403"):
                    opener.open(Request(url, data=body, headers={"Content-Type": "application/json", **headers}), timeout=4)
            assert desktop.started == []
            with opener.open(Request(url, data=body, headers={"X-Faded-Session": token, "Origin": origin,
                                                               "Content-Type": "application/json"}), timeout=4) as output:
                assert json.load(output)["startup"]["state"] == "starting"
            assert desktop.started == ["repair"]
        finally:
            listener.shutdown()
            thread.join()


def test_failed_recovery_leaves_shared_configuration_untouched(tmp_path):
    root = tmp_path / "checkpoint"
    root.mkdir()
    (root / "Start-FadedAI.bat").write_text("exit /b 0")
    config = root / "sweatcaster.toml"
    current = b'output_root = ["broken"'
    config.write_bytes(current)
    state = tmp_path / "app"
    state.mkdir()
    backend = Backend(root)
    backend.healthy = lambda **_: False

    class FailedProcess:
        def poll(self):
            return 1

    def launch():
        assert config.read_bytes() == current
        return FailedProcess()

    supervisor = Supervisor(backend, state, launch=launch)
    supervisor.start("repair")
    for _ in range(50):
        if supervisor.status()["state"] == "failed":
            break
        time.sleep(0.01)
    assert supervisor.status()["state"] == "failed"
    assert config.read_bytes() == current


def test_windows_rollback_updates_only_its_release_pointer(tmp_path):
    root = tmp_path / "WindowsApp"
    first, second = "A" * 20, "B" * 20
    for version in (first, second):
        release = root / "releases" / version
        release.mkdir(parents=True)
        (release / "start_fadedai_desktop.pyw").write_text("pass")
    pointer = root / "current-release.json"
    pointer.write_text(json.dumps({"current": second, "previous": first}))
    releases = DesktopReleases(root / "releases" / second)
    assert releases.previous() == first
    supervisor = Supervisor(Backend(None), tmp_path / "state", releases=releases)
    assert supervisor.start("rollback")["state"] == "rolledBack"
    assert json.loads(pointer.read_text()) == {"current": first, "previous": second}


def test_desktop_power_cycle_uses_existing_configuration(tmp_path, monkeypatch):
    root = tmp_path / "checkpoint"
    root.mkdir()
    (root / "Start-FadedAI.bat").write_text("exit /b 0")
    config = root / "sweatcaster.toml"
    config.write_text('port = 8765\noutput_root = "out"')
    backend = Backend(root)
    original_config = config.read_bytes()
    current = {"online": True}
    checks = []
    backend.healthy = lambda **_: current["online"]

    def request_shutdown(service, check_idle):
        assert service is backend
        check_idle()
        current["online"] = False

    def launch():
        current["online"] = True
        return None  # The first health check succeeds before the launcher handle is polled.

    def wait_for(state):
        deadline = time.monotonic() + 2
        while time.monotonic() < deadline and supervisor.status()["state"] != state:
            time.sleep(0.01)
        assert supervisor.status()["state"] == state

    monkeypatch.setattr("sweatcaster.desktop_power.stop_backend", request_shutdown)
    supervisor = Supervisor(backend, tmp_path / "state", launch=launch, check_idle=lambda: checks.append("idle"))
    supervisor.start("stop")
    wait_for("stopped")
    assert checks == ["idle"] and not backend.healthy(paired=True)
    supervisor.start("start")
    wait_for("ready")
    assert backend.healthy(paired=True)
    assert config.read_bytes() == original_config


def test_shutdown_checks_shared_song_jobs_before_render_queues(monkeypatch):
    desktop = Desktop.__new__(Desktop)
    desktop.jobs = lambda: {"jobs": []}
    desktop._coordinator_idle = lambda: True
    desktop._power_jobs = lambda _: [{"state": "rendering"}]
    monkeypatch.setattr("sweatcaster.desktop_power.check_render_queues",
                        lambda: pytest.fail("A busy song should stop the shutdown"))
    with pytest.raises(DesktopError, match="Sangstudiet"):
        desktop.check_power_idle()


@pytest.mark.parametrize("selected", [None, "qwen3.5:2b"])
def test_private_chat_stays_local_with_real_result_shape(tmp_path, selected):
    class NoBackend:
        def healthy(self, **_):
            pytest.fail("Private chat reached the shared PC backend")

    class FakeModel:
        def chat(self, messages, model=None, *, allow_installed):
            assert messages[-1] == {"role": "user", "content": "Hej"}
            assert model == selected
            assert allow_installed
            return {"model": model or "qwen2.5:7b", "text": "Hej med dig."}

    studios = Studios(NoBackend(), FakeModel(), tmp_path, launch=lambda operation: operation())
    job = studios.submit({"kind": "chat", "prompt": "Hej", "model": selected, "private": True})
    assert job["private"]
    assert job["state"] == "ready"
    assert job["result"]["text"] == "Hej med dig."
    assert not list(tmp_path.iterdir())


def test_chat_uses_desktop_default_when_the_tool_container_is_offline(tmp_path, monkeypatch):
    import sys
    from types import SimpleNamespace

    monkeypatch.setitem(sys.modules, "sweatcaster.model_ids",
                       SimpleNamespace(tag_for=lambda model: {"known-model": "qwen3.5:2b"}.get(model)))

    class ToolContainerOffline:
        def healthy(self, **_):
            return True

        def request(self, path, **request):
            if path == "/api/v2/models":
                return {"models": [{"id": "known-model", "available": True}]}
            assert request["body"]["model_id"] == "known-model"
            raise DesktopError("Agentværktøjerne mangler.", 503)

    class FakeModel:
        def preferred_model(self):
            return "qwen3.5:2b"

        def chat(self, messages, model, allow_installed):
            assert model == "qwen3.5:2b"
            assert allow_installed
            return {"model": model, "text": "Klar"}

    studios = Studios(ToolContainerOffline(), FakeModel(), tmp_path, launch=lambda operation: operation())
    job = studios.submit({"kind": "chat", "prompt": "Svar kort."})
    assert job["state"] == "ready"
    assert job["result"]["route"] == "Ollama · lokal chat"
    assert job["result"]["text"] == "Klar"


@pytest.mark.parametrize("route", ["paired", "paired-tool", "paired-different", "paired-timeout", "direct", "private"])
def test_auto_chat_routes_once_and_reports_completed_model(tmp_path, monkeypatch, route):
    import sys
    from types import SimpleNamespace
    from sweatcaster.desktop_runtime import DesktopConnectionError

    tags = {"coder": "qwen2.5-coder:7b", "general": "qwen2.5:7b"}
    selection = {"model": tags["coder"], "modelTitle": "Qwen Coder", "autoReason": "Valgt til kode.", "digest": "v1"}
    evidence, selections, direct = [], [], []
    monkeypatch.setitem(sys.modules, "sweatcaster.model_ids", SimpleNamespace(tag_for=tags.get))

    def healthy(**_):
        assert route != "private"
        return route != "direct"

    def request(path, **args):
        if path == "/api/v2/models":
            return {"models": [{"id": key, "label": key.capitalize()} for key in tags]}
        assert path == "/api/v2/chat"
        assert args["body"]["model_id"] == "coder" and args["body"]["bot_id"] == "adam"
        if route == "paired-timeout":
            raise DesktopConnectionError("Forbindelsen blev afbrudt", 503)
        used = "general" if route == "paired-different" else "coder"
        events = [{"type": "tool_status"}] if route == "paired-tool" else []
        events.extend([{"type": "text", "content": "Hej"}, {"type": "done", "model_id": used}])
        return b"\n".join(b"data: " + json.dumps(event).encode() for event in events), "text/event-stream"

    def auto_model(messages):
        selections.append(messages[-1])
        return selection

    def chat(messages, *, model, allow_installed, private, auto_selection):
        assert model == "auto" and allow_installed and private == (route == "private")
        assert auto_selection == (None if private else selection)
        assert messages[-1]["content"] == "Skriv kode"
        direct.append(route)
        return {"text": "Hej", "model": selection["model"], "autoReason": selection["autoReason"]}

    models = SimpleNamespace(chat=chat, auto_model=auto_model, record_auto_result=lambda *args: evidence.append(args))
    studios = Studios(SimpleNamespace(healthy=healthy, request=request), models, tmp_path, launch=lambda task: task())
    job = studios.submit({"kind": "chat", "model": "auto", "private": route == "private", "agent": "adam",
                          "prompt": "Skriv kode", "history": [{"role": "user", "content": "Skriv kode"}]})
    assert len(selections) == (0 if route == "private" else 1)
    assert direct == ([route] if route in {"private", "direct"} else [])
    assert evidence == ([(tags["coder"], "v1", True)] if route == "paired" else [])
    if route == "paired-timeout":
        assert job["state"] == "failed"
    else:
        assert job["state"] == "ready"
        assert job["result"]["model"] == tags["general" if route == "paired-different" else "coder"]
        assert ("autoReason" in job["result"]) == (route != "paired-different")
    if route == "private":
        assert not list(tmp_path.iterdir())


@pytest.mark.parametrize("trigger", [{"action": "improveModels"}, {"message": "Arian, forbedr dit modelvalg!"}])
def test_model_assessment_selects_least_tested_eligible_installed_version(trigger):
    from types import SimpleNamespace

    desktop = Desktop.__new__(Desktop)
    candidate = {"id": "test:7b", "title": "Test 7B", "state": "installed", "autoEvidence": 0,
                 "version": "verified-version", "chatEligible": True, "actions": ["test"]}
    desktop.models = SimpleNamespace(inventory=lambda: {"engines": [], "models": [
        dict(candidate, id="profile:local", chatEligible=False), dict(candidate, id="old:7b", autoEvidence=5), candidate]})
    submitted = []
    desktop.model_action = lambda payload: submitted.append(payload) or {"job": {"state": "queued"}}
    desktop.idle = lambda: True
    assert "Test 7B" in desktop._repair_action(trigger)["reply"]
    assert submitted == [{"action": "assess", "id": "test:7b", "expectedVersion": "verified-version"}]
    desktop.idle = lambda: False
    assert "ledig" in desktop._repair_action(trigger)["reply"] and len(submitted) == 1


def test_improve_desktop_checks_running_engines_before_model_assessment():
    from types import SimpleNamespace

    desktop = Desktop.__new__(Desktop)
    checks = [{"state": "unavailable", "title": "Websøgning"}]
    action = {"id": "startSearch", "title": "Start websøgning"}
    desktop.backend = SimpleNamespace(healthy=lambda **_: True)
    desktop.agenda = SimpleNamespace(route=lambda body: None)
    desktop.repair = SimpleNamespace(
        microphone_help=lambda text: None,
        diagnose=lambda: {"checks": checks, "actions": [action], "summary": "Søgemotoren svarer ikke."},
        recommended_engine_repair=lambda rows: (rows[0], "Det virkede sidst."),
        propose=lambda name, target: {"id": "confirm-job", "title": action["title"]})
    result = desktop._repair_action({"message": "Forbedr dig selv"})
    assert result["confirmation"]["id"] == "confirm-job" and "virkede sidst" in result["reply"]
    assert result["checks"] == checks and "job" not in result
    desktop.tasks = SimpleNamespace(route=lambda body: {"ordinary": True})
    assert desktop._repair_action({"message": "Forbedr ikke dit modelvalg"}) == {"ordinary": True}


def test_voice_catalog_and_explicit_voice_use_the_existing_local_engine(tmp_path, monkeypatch):
    buffer = BytesIO()
    with wave.open(buffer, "wb") as audio:
        audio.setparams((1, 2, 16000, 0, "NONE", "not compressed"))
        audio.writeframes(b"\x00\x01" * 100)
    sample = buffer.getvalue()
    attempts = []

    class LocalSpeechBackend:
        def request(self, path, *, method="GET", body=None, **_):
            assert path == VOICES
            if method == "GET":
                return {"voices": ["kokoro-heart", "roest-mic", "christel", None, "roest-mic"]}
            attempts.append(body["voice"])
            if body["voice"] == "piper-da":
                raise DesktopError("Piper kunne ikke starte.", 503)
            return json.dumps({"audio": b64encode(sample).decode()}).encode(), "application/json"

    desktop = FixtureDesktop()
    desktop.studios = Studios(LocalSpeechBackend(), None, tmp_path)
    monkeypatch.setattr(desktop.studios, "_piper_ready", lambda: True)
    with server(desktop, 0) as listener:
        thread = Thread(target=listener.serve_forever)
        thread.start()
        try:
            origin = f"http://127.0.0.1:{listener.server_port}"
            opener = build_opener(ProxyHandler({}))
            headers = {"Content-Type": "application/json", "X-Faded-Session": listener.session}
            catalog_url = origin + "/api/desktop/voice/catalog"
            with pytest.raises(HTTPError, match="403"):
                opener.open(catalog_url, timeout=4)
            with opener.open(Request(catalog_url, headers=headers), timeout=4) as output:
                catalog = json.load(output)
            assert catalog == {"defaultVoice": "piper-da", "voices": [
                {"id": "piper-da", "name": "Talesyntese", "engine": "Piper", "language": "da-DK", "ready": True},
                {"id": "roest-mic", "name": "Mic", "engine": "Røst", "language": "da-DK", "ready": True},
                {"id": "kokoro-heart", "name": "Heart", "engine": "Kokoro", "language": "en-US", "ready": True},
            ]}

            def speak(**body):
                return opener.open(Request(origin + "/api/desktop/voice/speak", headers=headers,
                                           data=json.dumps({"text": "Good morning.", **body}).encode()), timeout=4)

            with speak(voice="kokoro-heart") as output:
                assert output.headers.get_content_type() == "audio/wav"
                assert output.read() == sample
            with pytest.raises(HTTPError, match="503"):
                speak(voice="piper-da")
            with pytest.raises(HTTPError, match="409"):
                speak(voice="roest-lumi")
            with pytest.raises(HTTPError, match="422"):
                speak(voice="christel")
            with speak() as output:
                assert output.read() == sample
            assert attempts == ["kokoro-heart", "piper-da", "piper-da", "roest-mic"]
        finally:
            listener.shutdown()
            thread.join()


def test_build_conversation_reads_status_and_leaves_push_for_review():
    calls = []

    class BuildService:
        def latest(self, run=None):
            calls.append(("latest", run))
            return {"build": {"number": run or 126, "status": "in_progress"},
                    "repair": {"id": "repair-126", "canPush": True}}

        def start(self, body):
            calls.append(("start", body["run"]))
            return {"id": "repair-125", "state": "diagnosing"}

        def push(self, *_):
            pytest.fail("A voice or chat turn must not publish the pending diff.")

    desktop = Desktop.__new__(Desktop)
    desktop.ci = BuildService()
    assert desktop.build_conversation("Lav et billede af en robot.") is None
    status = desktop.build_conversation("Hvordan går build 124?")
    assert status["reply"] == "Build 124 kører."
    repair = desktop.build_conversation("Ret build 125.")
    assert repair["ciJob"]["id"] == "repair-125"
    assert repair["linkPage"] == "ci"
    confirmation = desktop.build_conversation("Push rettelsen")
    assert confirmation["ciJob"]["canPush"]
    assert "Push og byg" in confirmation["reply"]
    assert calls == [("latest", 124), ("start", 125), ("latest", None)]


def test_new_desktop_task_confirmations_reach_the_task_service():
    body = {"confirmation": "task-618af2dc-b29c-4c48-b337-f7c18bab6b5d"}

    class Tasks:
        def route(self, supplied):
            assert supplied == body
            return {"reply": "Opgaven er startet.", "job": {"id": "window-1"}}

    desktop = Desktop.__new__(Desktop)
    desktop.tasks = Tasks()
    assert desktop._repair_action(body)["job"]["id"] == "window-1"


def test_arian_keeps_confirmed_reference_and_vocal_intent_with_media_job(tmp_path):
    from types import SimpleNamespace

    reference = "1" * 32
    requests = []
    tracked = []

    def references(ids, kind):
        assert ids == [reference] and kind == "audio"
        return [{"id": reference, "kind": "audio"}]

    def submit(request):
        requests.append(request)
        return {"id": "test-song", "kind": request["kind"]}

    desktop = Desktop.__new__(Desktop)
    desktop.tasks = SimpleNamespace(record_job=tracked.append)
    desktop.studios = SimpleNamespace(inputs=SimpleNamespace(references=references), submit=submit)
    body = {"message": "Arian, lav den om til house og behold vokalen", "referenceKind": "audio", "references": [reference]}
    response = desktop.file_task(body)
    assert requests == [{"kind": "song", "prompt": body["message"], "references": [reference],
                         "songMode": "remix", "preserveRecordedVocal": True, "instrumental": False}]
    assert response["job"] == tracked[0]
    assert desktop.file_task({**body, "message": "Lav ikke et remix, jeg spørger kun om status"}) is None
