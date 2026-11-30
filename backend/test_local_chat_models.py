import json
from pathlib import Path
from types import SimpleNamespace

import pytest

from install_local_chat_models import stage_local_model_support
from sweatcaster import bot_computers, bot_task_models, local_chat_models, ollama_runtime

ROOT = Path(__file__).resolve().parents[1]


def test_catalog_stage_preserves_previous_models_and_is_idempotent(tmp_path):
    source = ('MODEL_TAGS = {\n    "existing": "existing:1b",\n}\n'
              'TAG_IDS = {tag: id for id, tag in MODEL_TAGS.items()}\n'
              'MODEL_LABELS = {\n    "existing": "Existing",\n}\n'
              'MODEL_CAPABILITIES = {\n    "existing": ["chat"],\n}\n'
              'TEXT_MODEL_TAGS = tuple(MODEL_TAGS.values())\n')
    gate = 'def profile(payload):\n    if payload["model"] in {"qwen3.5:9b", "qwen3.5:4b"}:\n        payload["think"] = False\n'
    (tmp_path / "model_ids.py").write_text(source)
    (tmp_path / "ollama_gate.py").write_text(gate)
    staged = {}
    stage_local_model_support(tmp_path, staged)
    namespace = {}
    exec(staged[tmp_path / "model_ids.py"][1], namespace)
    assert namespace["MODEL_TAGS"]["existing"] == "existing:1b"
    qwen = "qwen35-9b-hauhaucs-aggressive"
    tag = local_chat_models.MODELS[qwen]["tag"]
    assert namespace["TAG_IDS"][tag] == qwen
    assert namespace["MODEL_CAPABILITIES"][qwen] == ["chat", "text", "code"]
    assert tag in namespace["TEXT_MODEL_TAGS"]
    first = dict(staged)
    stage_local_model_support(tmp_path, staged)
    assert staged == first
    assert (tmp_path / "model_ids.py").read_text() == source  # Staging never deploys.


def test_local_options_do_not_require_cloud_credentials(monkeypatch):
    monkeypatch.setattr(bot_task_models, "credential_path", lambda: None)
    tag = local_chat_models.MODELS["dolphin3-8b"]["tag"]
    monkeypatch.setattr(ollama_runtime, "installed_tags", lambda settings: {tag})
    assert bot_task_models.available_models(object()) == ["dolphin3-8b"]
    monkeypatch.setattr(ollama_runtime, "installed_tags", lambda settings: None)
    assert bot_task_models.available_models(object()) == []


def test_paired_computer_status_advertises_installed_local_models(monkeypatch):
    from fastapi import FastAPI, HTTPException
    from fastapi.testclient import TestClient
    from sweatcaster.bot_computer_routes import register_bot_computers
    from uuid import uuid4

    monkeypatch.setattr(bot_task_models, "credential_path", lambda: None)
    monkeypatch.setattr(ollama_runtime, "installed_tags", lambda settings: {"dolphin3:8b"})
    service = SimpleNamespace(status=lambda bot: {"id": bot, "status": "stopped"}, propose=None, derive_query=None)
    app = FastAPI()
    def authorize(request, settings):
        if request.headers.get("Authorization") != "Bearer fixture":
            raise HTTPException(401)
    register_bot_computers(app, object(), authorize, service=service)
    url = "/api/modules/v1/bot-computers/" + str(uuid4())
    with TestClient(app) as client:
        assert client.get(url).status_code == 401
        result = client.get(url, headers={"Authorization": "Bearer fixture"})
    assert result.status_code == 200
    assert result.json()["taskModels"] == ["dolphin3-8b"]


@pytest.mark.parametrize("model", list(local_chat_models.MODELS))
def test_explicit_local_job_stays_local_and_preserves_task_context(monkeypatch, model):
    settings = SimpleNamespace(ollama_num_ctx=8192, ollama_num_gpu=None)
    monkeypatch.setattr(local_chat_models, "installed", lambda settings: list(local_chat_models.MODELS))
    def cloud(*args):
        pytest.fail("A local task must never call OpenRouter")
    monkeypatch.setattr(bot_task_models, "reply", cloud)
    calls = []
    monkeypatch.setattr(bot_computers, "run_local_text", lambda *args, **kw: calls.append((args, kw)) or "Rapport")
    assert bot_computers.ollama_reports(settings)("Sammenlign", "Kildetekst", profile="Adam", model=model) == "Rapport"
    payload = calls[0][0][1]
    assert payload["model"] == local_chat_models.MODELS[model]["tag"]
    assert payload["options"]["num_ctx"] == 2048
    assert "Adam" in payload["messages"][1]["content"] and "Kildetekst" in payload["messages"][1]["content"]
    if model.startswith("qwen"):
        assert payload["think"] is False


def test_missing_local_model_never_falls_back(monkeypatch):
    monkeypatch.setattr(local_chat_models, "installed", lambda settings: [])
    with pytest.raises(bot_computers.BotComputerError, match="ikke installeret"):
        bot_computers.ollama_reports(object())("Opgave", None, model="dolphin3-8b")


@pytest.mark.parametrize("model", list(local_chat_models.MODELS))
def test_cloud_transport_rejects_local_ids_before_reading_credentials(model):
    with pytest.raises(bot_computers.BotComputerError):
        bot_task_models.reply(model, [])


@pytest.mark.parametrize("spec_name,swift_name", [
    ("qwen35_hauhaucs.json", "Qwen35HauhauCS.swift"),
    ("dolphin3_llama31_8b.json", "Dolphin8B.swift"),
])
def test_phone_and_pc_pin_the_same_model_artifact(spec_name, swift_name):
    spec = json.loads((ROOT / "backend" / spec_name).read_text(encoding="utf-8"))
    swift = (ROOT / "App" / swift_name).read_text(encoding="utf-8")
    for field in ("repository", "revision", "filename", "sha256"):
        assert '"' + spec[field] + '"' in swift
    assert str(spec["bytes"]) in swift.replace("_", "")
    assert len(spec["revision"]) == 40 and len(spec["sha256"]) == 64
