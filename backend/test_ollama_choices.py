"""Synthetic paired picker -> agent and Lumi. No model loads."""
from types import SimpleNamespace
import pytest
from fastapi import FastAPI
from fastapi.testclient import TestClient
from tests.conftest import make_settings
from sweatcaster import ollama_choices as oc, agent_conversation, bot_computers, lumi_companion
from sweatcaster.dto import ApiError

def test_paired_choices(tmp_path, monkeypatch):
    tags = ["example:1b", "example:1b", "embed:1b", "remote:1b", "example:cloud", "bad:local"]
    def metadata(client, origin, path, tag=None):
        if path == "tags":
            return {"models": [{"name": t, "size": 321} for t in tags]}
        if path == "ps":
            return {"models": [{"name": tags[0]}]}
        assert tag not in ("example:cloud", "bad:local")
        if tag == "remote:1b":
            return {"remote_host": "example.invalid", "capabilities": ["completion"]}
        return {"capabilities": ["embedding"] if tag == "embed:1b" else ["completion","tools","vision"]}
    monkeypatch.setattr(oc, "_get", metadata)
    def authorize(req, settings):
        if req.headers.get("Authorization") != "Bearer test":
            raise ApiError(401, "UNAUTHORIZED", "Pair first")
    app = FastAPI()
    agent_conversation.register_agent_chat(app, make_settings(tmp_path), authorize)
    client = TestClient(app)
    path = "/api/modules/v1/ollama-models"
    with pytest.raises(ApiError):
        client.get(path)
    client.headers["Authorization"] = "Bearer test"
    row, = client.get(path).json()["models"]
    assert row["loaded"] and row["size_bytes"] == 321 and "vision" in row["capabilities"]
    assert row["id"].startswith("ollama-")
    seen = []
    def answer(settings, payload, **kw):
        seen.append(payload["model"])
        return "Try a blue background for your drawing."
    monkeypatch.setattr(bot_computers, "run_local_text", answer)
    body = dict(modelID=row["id"], prompt="Suggest a colour", instructions="Help with drawing")
    for route in ["agent-chat", "agent-conversation"]:
        assert client.put("/api/modules/v1/"+route, json=body).status_code == 200
    class Model:
        def post(self, url, *, json, **kwargs):
            seen.append(json["model"])
            return SimpleNamespace(raise_for_status=lambda: None, json=lambda: {"message":{"content":"Try a blue background for your drawing."}})
    lumi_companion.chat("Suggest a colour", client=Model(), model_id=row["id"], language="en-US")
    assert seen == ["example:1b"] * 3
    tags[:] = ["replacement:2b"]
    assert client.get(path).json()["models"][0]["id"] != row["id"]
    with pytest.raises(ApiError):
        client.put("/api/modules/v1/agent-chat", json=body)
    with pytest.raises(ApiError):
        lumi_companion.chat("Suggest a colour", client=Model(), model_id=row["id"])
    assert len(seen) == 3

def test_nonlocal_origin():
    with pytest.raises(ValueError):
        list(oc.choices("https://example.invalid", {}, {}))
