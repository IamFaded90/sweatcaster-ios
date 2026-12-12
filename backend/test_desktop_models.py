"""Modelcenter uses real mutation boundaries with a simulated Ollama disk."""
from contextlib import contextmanager
import base64
import json
from threading import Thread
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from types import SimpleNamespace

import pytest

from sweatcaster.desktop_models import DesktopModels, GIB, LibraryIndex, ModelError, Ollama, Registry, fit_model

SMALL = "qwen3.5:2b"
OLD, NEW = "a" * 64, "b" * 64
HARDWARE = {"diskFree": 10 * GIB, "memoryTotal": 16 * GIB, "memoryUsed": 6 * GIB,
            "gpus": [{"name": "GPU", "totalMiB": 8192, "usedMiB": 1024}]}


class FixtureOllama:
    def __init__(self):
        self.installed = {}
        self.loaded = {}
        self.probes = []
        self.copies = []
        self.fail_test = False

    def add(self, tag, digest):
        self.installed[tag] = {"size": 2 * GIB, "digest": digest}

    def models(self, endpoint="/api/tags"):
        return self.installed.copy() if endpoint == "/api/tags" else self.loaded

    def pull(self, tag, progress, *, size=None):
        progress(50)
        self.add(tag, NEW)

    def test(self, tag, kind):
        self.probes.append((tag, kind))
        if self.fail_test:
            raise ModelError("Intet svar fra den nye model.")

    def chat(self, tag, _messages, *, probe=False):
        if probe and tag.startswith("qwen2.5-coder:"):
            return '{"sum":12}'
        return "13:45" if probe else f"Svar fra {tag}"

    def call(self, endpoint, body):
        assert endpoint == "/api/copy"
        source, destination = body["source"], body["destination"]
        self.copies.append((source, destination))
        self.installed[destination] = self.installed[source].copy()


class FixtureRegistry:
    def newest(self):
        return {"eksempel-vision": {"vision"}, "eksempel-cloud": {"cloud"}}

    def manifest(self, tag):
        return {"digest": NEW, "size": 2 * GIB} if tag in (SMALL, "eksempel-vision:latest") else None


@pytest.fixture
def center(tmp_path):
    return DesktopModels(state_path=tmp_path / "desktop.json", ollama=FixtureOllama(), registry=FixtureRegistry(),
                         media=lambda _hardware: ([], []), hardware=lambda: HARDWARE, launch=lambda task: task())


def act(center, tag, action):
    return center.request({"id": tag, "action": action, "confirmed": True})


def test_suggested_new_models_are_local_and_fit_explanation_is_measured(center):
    inventory = center.inventory(discover=True)
    rows = {model["id"]: model for model in inventory["models"]}
    assert set(rows) == {SMALL, "eksempel-vision:latest"}
    assert rows[SMALL]["fit"]["state"] == "fit"
    assert rows[SMALL]["sourceUrl"] == f"https://ollama.com/library/{SMALL}"
    assert rows["eksempel-vision:latest"]["recent"]
    assert "billeder" in rows["eksempel-vision:latest"]["use"]
    assert rows[SMALL]["actions"] == ["download"]
    assert fit_model(2 * GIB, {**HARDWARE, "diskFree": GIB})["state"] == "blocked"
    assert fit_model(2 * GIB, {**HARDWARE, "gpus": []})["state"] == "limited"


def test_after_download_a_real_probe_runs_before_activation(center):
    with pytest.raises(ModelError, match="Tjek modellens"):
        act(center, SMALL, "download")
    center.inventory(discover=True)
    with pytest.raises(ModelError, match="Godkend"):
        center.request({"id": SMALL, "action": "download", "confirmed": "true"})
    assert act(center, SMALL, "activate")["state"] == "failed"
    start = act(center, SMALL, "download")
    assert start["state"] == "ready" and start["percent"] == 100
    assert center.ollama.probes == [(SMALL, "chat")]
    assert center.inventory()["selectedModel"] is None
    assert act(center, SMALL, "activate")["state"] == "ready"
    assert center.inventory()["selectedModel"] == SMALL
    assert center.chat([{"role": "user", "content": "Hej"}]) == {"model": SMALL, "text": f"Svar fra {SMALL}"}
    reopened = DesktopModels(state_path=center.state_path, ollama=center.ollama)
    assert reopened.preferences["selectedModel"] == SMALL


def test_chat_uses_existing_local_default_without_modelcenter_activation(center):
    baseline = "qwen2.5:7b"
    center.settings = SimpleNamespace(ollama_model=baseline)
    center.ollama.add(baseline, OLD)
    center.ollama.add(SMALL, NEW)
    assert center.chat([], allow_installed=True)["model"] == baseline
    center.preferences["selectedModel"] = SMALL
    assert center.chat([], allow_installed=True)["model"] == SMALL
    assert center.chat([], model=baseline, allow_installed=True)["model"] == baseline
    center.ollama.installed.pop(SMALL)
    assert center.chat([], allow_installed=True)["model"] == baseline
    with pytest.raises(ModelError, match="installeret lokal chatmodel"):
        center.chat([], model=SMALL, allow_installed=True)
    assert not center.preferences["verified"]
    assert not center.state_path.exists()


def test_failed_update_restores_digest_and_original_availability(center):
    center.ollama.add(SMALL, OLD)
    assert act(center, SMALL, "test")["state"] == "ready"
    assert act(center, SMALL, "activate")["state"] == "ready"
    row, *_ = center.inventory(discover=True)["models"]
    assert row["updateAvailable"] and row["version"] == OLD and row["candidateVersion"] == NEW

    center.ollama.fail_test = True
    update = act(center, SMALL, "update")
    assert update["state"] == "failed" and "er gendannet" in update["detail"]
    assert center.ollama.installed[SMALL]["digest"] == OLD
    assert center.preferences["verified"][SMALL] == OLD
    assert center.chat([])["model"] == SMALL


def test_successful_update_can_return_to_verified_backup(center):
    center.ollama.add(SMALL, OLD)
    center.inventory(discover=True)
    assert act(center, SMALL, "update")["state"] == "ready"
    assert center.ollama.installed[SMALL]["digest"] == NEW
    assert act(center, SMALL, "rollback")["state"] == "ready"
    assert center.ollama.installed[SMALL]["digest"] == OLD
    assert center.preferences["verified"][SMALL] == OLD


def test_busy_pc_never_starts_local_generation_or_download(center):
    center.ollama.add(SMALL, OLD)
    center.is_idle = lambda: False
    assert act(center, SMALL, "test")["state"] == "failed"
    assert center.ollama.probes == []


def test_chat_and_testing_take_the_shared_pc_model_lease(center):
    entries = []

    @contextmanager
    def guard(tag):
        entries.append(("enter", tag))
        try:
            yield
        finally:
            entries.append(("leave", tag))

    center.lease = guard
    center.ollama.add(SMALL, OLD)
    assert act(center, SMALL, "test")["state"] == "ready"
    center.chat([], model=SMALL)
    assert entries == [("enter", SMALL), ("leave", SMALL)] * 2
    center.ollama.add(SMALL, NEW)
    with pytest.raises(ModelError, match="Prøv modellen"):
        center.chat([], model=SMALL)


def test_local_show_marks_loaded_without_asking_registry(center):
    center.ollama.add(SMALL, OLD)
    center.ollama.loaded[SMALL] = {"size_vram": GIB}
    center.registry = object()
    view = center.inventory()
    row, = view["models"]
    assert row["state"] == "loaded" and row["loadedVram"] == GIB and row["version"] == OLD


def test_registry_only_accepts_real_weights_and_public_model_links(monkeypatch):
    manifest = {"schemaVersion": 2, "layers": [{"size": GIB, "mediaType": "application/vnd.ollama.image.model"}]}
    registry = Registry()
    calls = []

    def request(url):
        calls.append(url)
        return json.dumps(manifest).encode()

    monkeypatch.setattr(registry, "get", request)
    assert registry.manifest("outside.example/other:1b") is None
    assert registry.manifest("local:1b-cloud") is None
    assert registry.manifest("local:1b")["size"] == GIB
    assert calls == ["https://registry.ollama.ai/v2/library/local/manifests/1b"]
    manifest["layers"][0]["size"] = 42
    assert registry.manifest("local:1b") is None

    finder = LibraryIndex()
    finder.feed('<a href="/library/demo-vision"><span>vision</span></a>'
                '<a href="https://elsewhere.test/library/demo"><span>tools</span></a>')
    assert finder.models == {"demo-vision": {"vision"}}


def test_ollama_http_reads_progress_and_proves_actual_chat():
    responses = []

    class Engine(BaseHTTPRequestHandler):
        def do_POST(self):
            body = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
            responses.append((self.path, body))
            self.send_response(200)
            self.end_headers()
            if self.path == "/api/pull":
                self.wfile.write(json.dumps({"digest": OLD, "total": 10, "completed": 5}).encode() + b"\n")
                self.wfile.write(b'{"status":"success"}\n')
            elif self.path == "/api/show":
                self.wfile.write(b'{"capabilities":["completion"]}')
            elif self.path == "/api/chat":
                self.wfile.write(b'{"message":{"content":"Klar"}}')

        def log_message(self, *_):
            pass

    with ThreadingHTTPServer(("127.0.0.1", 0), Engine) as server:
        thread = Thread(target=server.serve_forever)
        thread.start()
        try:
            engine = Ollama(f"http://127.0.0.1:{server.server_port}")
            progress = []
            engine.pull(SMALL, progress.append)
            engine.test(SMALL, "chat")
        finally:
            server.shutdown()
            thread.join()
    assert progress == [50]
    assert [item[0] for item in responses] == ["/api/pull", "/api/show", "/api/chat"]
    assert responses[2][1]["options"]["num_ctx"] == 2048
    with pytest.raises(ValueError):
        Ollama("http://server.example:11434")


def test_private_chat_does_not_send_messages_to_a_remote_model(monkeypatch):
    engine = Ollama("http://127.0.0.1:11434")
    calls = []

    def call(endpoint, body):
        calls.append((endpoint, body))
        return {"remote_host": "https://example.com", "capabilities": ["completion"]}

    monkeypatch.setattr(engine, "call", call)
    with pytest.raises(ModelError, match="ekstern server"):
        engine.chat(SMALL, [{"role": "user", "content": "Privat tekst"}])
    assert calls == [("/api/show", {"model": SMALL})]


def test_model_list_explains_the_service_profile_and_the_installed_variants(center):
    profile, hauhau, lumimaid = ("iamfaded:local", "hf.co/HauhauCS/Qwen3.5-9B-Uncensored-HauhauCS-Aggressive:Q4_K_M",
                                 "hf.co/bartowski/Lumimaid-v0.2-12B-GGUF:Q4_K_M")
    for tag in [profile, hauhau, lumimaid, "qwen2.5:7b", "gemma4:e2b-it-q4_K_M"]:
        center.ollama.add(tag, OLD)
    center.ollama.installed[profile]["details"] = {"parent_model": "qwen2.5:7b"}
    rows = {r["id"]: r for r in center.inventory()["models"]}
    assert rows[profile]["title"] == "Qwen 2.5 · 7B (lokal profil)"
    assert not rows[profile]["chatEligible"] and rows[profile]["actions"] == []
    assert rows["qwen2.5:7b"]["chatEligible"]
    assert rows[hauhau]["title"].startswith("Qwen 3.5 · 9B") and "rollespil" in rows[hauhau]["use"]
    assert "Karakterdialog" in rows[lumimaid]["use"]
    assert rows["gemma4:e2b-it-q4_K_M"]["title"] == "Gemma 4 · E2B"


def test_auto_only_selects_a_local_suitable_installed_chat_model(center):
    coder, chat = "qwen2.5-coder:7b", "qwen3.5:4b"
    center.ollama.add(coder, OLD)
    center.ollama.add(chat, NEW)
    for tag in ("bge-m3:latest", "x:cloud", "fadedai-backup-test:latest", "iamfaded:local", "giant-coder:40b"):
        center.ollama.add(tag, OLD)
    center.ollama.installed["giant-coder:40b"]["size"] = 48 * GIB
    code = [{"role": "user", "content": "forklar koden i Python"}]
    # On a PC with partial GPU offload the generalist can tie the specialist on total score.
    center.ollama.installed[coder]["size"] = 6 * GIB
    answer = center.chat(code, "auto")
    assert (answer["model"], answer["modelTitle"]) == (coder, "Qwen 2.5 Coder · 7B")
    assert "kode" in answer["autoReason"]
    assert center.auto_model([{"role": "user", "content": "hej"}])["model"] == chat
    assert center.chat(code, chat, allow_installed=True)["model"] == chat
    center.ollama.installed.pop(chat)
    center.ollama.installed.pop(coder)
    with pytest.raises(ModelError, match="egnet lokal model"):
        center.auto_model(code)


def test_auto_learns_from_scored_probe_by_version_and_keeps_private_chat_out(center, monkeypatch):
    coder, chat = "qwen2.5-coder:7b", "qwen3.5:9b"
    center.ollama.add(coder, OLD)
    center.ollama.add(chat, NEW)
    words = "en privat sætning om python"
    code = [{"role": "user", "content": words}]
    assert center.chat(code, "auto", private=True)["model"] == coder
    assert not center.outcomes and not center.outcomes_path.exists()
    probe = {"action": "assess", "id": coder, "expectedVersion": OLD}
    assert center.request(dict(probe, expectedVersion=NEW))["state"] == "failed"
    assert center.outcomes == {}
    assert center.request(probe)["state"] == "ready"
    monkeypatch.setattr(center.ollama, "chat", lambda *a, **k: "helt forkert")
    assert center.request(probe)["state"] == "failed"
    assert center.auto_model(code)["model"] == chat
    # Manual selection can still choose the coder model, independent of Auto's scoring.
    assert center.chat(code, coder, allow_installed=True)["model"] == coder
    assert center.outcomes == {OLD: [True, False]}
    reopened = DesktopModels(state_path=center.state_path, ollama=center.ollama, hardware=lambda: HARDWARE)
    assert reopened.auto_model(code)["model"] == chat and words not in center.outcomes_path.read_text()
    assert next(row for row in center.inventory()["models"] if row["id"] == coder)["autoEvidence"] == 2
    old_selection = center.auto_model(code)
    center.ollama.add(chat, "c" * 64)
    with pytest.raises(ModelError, match="Modelversionen skiftede"):
        center.chat(code, "auto", auto_selection=old_selection)
    center.ollama.add(coder, "d" * 64)
    assert center.auto_model(code)["model"] == coder


def test_auto_probe_ignores_outages_and_a_version_change(center, monkeypatch):
    center.ollama.add(SMALL, OLD)
    probe = {"action": "assess", "id": SMALL, "expectedVersion": OLD}
    def unavailable(*a, **kw):
        raise ModelError("Ollama er offline")
    monkeypatch.setattr(center.ollama, "chat", unavailable)
    assert center.request(probe)["state"] == "failed" and center.outcomes == {}
    def swapped(*a, **kw):
        center.ollama.add(SMALL, NEW)
        return "KLAR"
    monkeypatch.setattr(center.ollama, "chat", swapped)
    assert center.request(probe)["state"] == "failed" and center.outcomes == {}


@pytest.mark.parametrize(("tag", "answer", "label"), [
    ("qwen2.5-coder:7b", '{ "sum": 12 }', "Beregning og JSON"),
    ("qwen3-vl:4b", "Rød.", "Farvegenkendelse"),
    ("dolphin3:8b", "adam", "Karakterens hukommelse"),
    (SMALL, "13:45", "Udtræk fra en dansk besked"),
])
def test_auto_checks_a_task_suited_to_each_model(center, monkeypatch, tag, answer, label):
    seen = []
    def reply(_tag, messages, *, probe):
        assert probe
        seen.append(messages[0])
        return answer
    center.ollama.add(tag, OLD)
    monkeypatch.setattr(center.ollama, "chat", reply)
    result = center.request({"action": "assess", "id": tag, "expectedVersion": OLD})
    assert result["state"] == "ready" and label in result["detail"]
    assert len(seen) == 1 and center.outcomes == {OLD: [True]}
    if tag == "qwen3-vl:4b":
        image, = seen[0]["images"]
        import struct
        import zlib
        png = base64.b64decode(image, validate=True)
        assert png[:8] == b"\x89PNG\r\n\x1a\n" and png[37:41] == b"IDAT"
        size = struct.unpack(">I", png[33:37])[0]
        assert zlib.decompress(png[41:41 + size]) == (b"\x00" + b"\xff\x00\x00" * 64) * 64


def test_auto_does_not_learn_from_a_version_replaced_during_chat(center, monkeypatch):
    center.ollama.add(SMALL, OLD)
    def reply(_tag, _messages):
        center.ollama.add(SMALL, NEW)
        return "Samtalens svar"
    monkeypatch.setattr(center.ollama, "chat", reply)
    assert center.chat([], model="auto")["text"] == "Samtalens svar"
    assert not center.outcomes


def test_preview_matches_actual_local_selection_without_model_calls(center, monkeypatch):
    center.ollama.add("qwen3.5:4b", OLD)
    center.ollama.add("qwen2.5-coder:7b", NEW)
    center.ollama.add("iamfaded:local", OLD)
    center.ollama.add("x:cloud", OLD)
    monkeypatch.setattr(center.ollama, "chat", lambda *args: pytest.fail("A preview cannot send a prompt"))
    preview = center.inventory()["autoPreview"]
    assert preview["state"] == "available"
    examples = {"chat": {"role":"user","content":"Hej"}, "code":{"role":"user","content":"Python"},
                "agent":{"role":"system","content":"AGENT_WORKFLOW"}, "analysis":{"role":"user","content":"Sammenlign"},
                "creative":{"role":"user","content":"Digt"}, "vision":{"role":"user","images":["test"]}}
    for task, example in examples.items():
        assert preview["choices"][task]["id"] == center.auto_model([example])["model"]
    assert "iamfaded" not in str(preview) and "x:cloud" not in str(preview)
    assert not center.ollama.probes
    center.outcomes[NEW] = [False,False,False]
    updated = center.inventory()["autoPreview"]["choices"]
    assert updated["code"]["id"] == center.auto_model([examples["code"]])["model"]
    assert updated["code"]["id"] != preview["choices"]["code"]["id"]


def test_preview_has_real_missing_busy_and_disconnected_states(center, monkeypatch):
    assert center.inventory()["autoPreview"]["state"] == "missing"
    center.ollama.add("qwen2.5-coder:7b", NEW)
    center.active = "test"
    preview = center.inventory()["autoPreview"]
    assert preview["state"] == "busy" and "vision" not in preview["choices"]
    def offline(*args):
        raise ModelError("Offline")
    monkeypatch.setattr(center.ollama, "models", offline)
    assert center.inventory()["autoPreview"] == {"state":"offline", "choices":{}}


def test_read_only_desktop_review_never_starts_a_repair_or_returns_process_list():
    from sweatcaster.desktop_app import Desktop
    checks = [{"title":"RAM", "state":"warning", "detail":"0,8 GB ledig"}]
    actions = [{"id":"openTaskManager", "title":"Åbn Jobliste"}]
    report = {"summary":"Tjek RAM", "checks":checks, "actions":actions, "resources":{"secret":"private process"}}
    app = SimpleNamespace(repair=SimpleNamespace(diagnose=lambda: report, guided_repair=lambda _:None))
    reply = Desktop._repair_action(app, {"action":"inspectDesktop"})
    assert reply == {"reply":"Tjek RAM", "inspection":True, "checks":checks, "actions":actions, "recommended":None}
