import asyncio
import json
from types import SimpleNamespace

import pytest
from fastapi import FastAPI, Request, Response

from sweatcaster import code_tabs
from sweatcaster.bot_computers import BotComputerError, ModelBusy
from sweatcaster.dto import ApiError


ROUTE = "/api/modules/v1/code-tabs/draft"
HEADERS = [(b"authorization", b"Bearer paired")]
HTML = ('<!doctype html><html lang="da"><head><title>Lyd</title></head>'
        '<body><label>Vælg lyd<input type="file" accept="audio/*"></label>'
        '<audio controls></audio><script>document.querySelector("input").addEventListener("change", e => {'
        'const file=e.target.files[0];if(file)document.querySelector("audio").src=URL.createObjectURL(file);'
        '});</script></body></html>')
DRAFT = {"title": "Lydrum", "summary": "Afspil din valgte lydfil.", "html": HTML}


def draft_endpoint(monkeypatch, generate, *, model="qwen3.5:9b", num_ctx=4096):
    settings = SimpleNamespace(ollama_model=model, ollama_num_ctx=num_ctx, ollama_num_gpu=None)
    app = FastAPI()

    def authorize(request, original_settings):
        assert original_settings is settings
        if request.headers.get("Authorization") != "Bearer paired":
            raise ApiError(401, "UNAUTHORIZED", "Pair this iPhone.")

    monkeypatch.setattr(code_tabs, "run_local_text", generate)
    code_tabs.register_code_tabs(app, settings, authorize)
    endpoint = next(route.endpoint for route in app.routes if route.path == ROUTE and "PUT" in route.methods)

    def draft(body, *, paired=True, chunks=None):
        response = Response()
        messages = iter(chunks if chunks is not None else (json.dumps(body).encode(),))

        async def receive():
            assert paired, "Pairing must be checked before receiving the body"
            chunk = next(messages, None)
            return {"type": "http.request", "body": chunk or b"", "more_body": chunk is not None}

        request = Request({"type": "http", "headers": HEADERS if paired else []}, receive)
        return asyncio.run(endpoint(request, response)), response

    return draft


def test_paired_draft_response_and_revision_use_the_pinned_local_model(monkeypatch):
    calls = []

    def generate(_settings, payload, *, purpose):
        assert purpose == "code-tabs"
        assert payload["model"] == "qwen3.5:9b" and payload["format"] == "json" and not payload["stream"]
        calls.append(json.loads(payload["messages"][-1]["content"]))
        return json.dumps(DRAFT)

    draft = draft_endpoint(monkeypatch, generate)
    with pytest.raises(ApiError) as denied:
        draft({"brief": "Et lydrum"}, paired=False)
    assert denied.value.status_code == 401
    assert calls == []
    initial, response = draft({"brief": " Et lydrum "})
    assert initial == DRAFT
    assert response.headers["Cache-Control"] == "no-store"
    revision, _ = draft({"brief": "En større afspiller", "previous_html": HTML})
    assert revision == DRAFT
    assert calls == [{"brief": "Et lydrum"}, {"brief": "En større afspiller", "previous_html": HTML}]


def test_draft_bounds_the_stream_before_parsing_or_starting_inference(monkeypatch):
    def unexpected(*_args, **_kwargs):
        pytest.fail("invalid request must be rejected before inference")

    def too_large():
        yield b" " * code_tabs.MAX_REQUEST_BYTES
        yield b" "
        pytest.fail("must stop reading when the limit is exceeded")

    draft = draft_endpoint(monkeypatch, unexpected)
    with pytest.raises(ApiError) as oversized:
        draft(None, chunks=too_large())
    assert oversized.value.status_code == 413
    with pytest.raises(ApiError) as malformed:
        draft(None, chunks=[b'{"brief":'])
    assert malformed.value.status_code == 422


@pytest.mark.parametrize("body", [
    {"brief": "  "},
    {"brief": "a" * 1_201},
    {"brief": "Lyd", "previous_html": None},
    {"brief": "Lyd", "previous_html": HTML.replace("<audio", "<audio src='https://invalid.example/song.mp3'")},
    {"brief": "Lyd", "previous_html": HTML.replace("<body>", "<body>" + "å" * code_tabs.MAX_HTML_BYTES)},
    {"brief": "Lyd", "previous_html": HTML.replace("<body>", "<body><p>" + "t" * 13_000 + "</p>")},
    {"brief": "Lyd", "model": "unconfigured"},
])
def test_invalid_input_never_reaches_generation(monkeypatch, body):
    def unexpected(*_args, **_kwargs):
        pytest.fail("invalid brief must be rejected before inference")

    with pytest.raises(ApiError) as invalid:
        draft_endpoint(monkeypatch, unexpected)(body)
    assert invalid.value.status_code == 422


@pytest.mark.parametrize("draft", [
    dict(DRAFT, title="a" * 49),
    dict(DRAFT, summary="a" * 401),
    dict(DRAFT, extra="value"),
    dict(DRAFT, html="<html><body></body></html>"),
    dict(DRAFT, html=HTML.replace("</html>", "")),
    dict(DRAFT, html=HTML.replace("<head>", "<head><meta http-equiv='refresh' content='0;https://invalid.example'>")),
    dict(DRAFT, html=HTML.replace("<body>", "<body><iframe></iframe>")),
])
def test_incomplete_or_externally_dependent_result_is_rejected(monkeypatch, draft):
    with pytest.raises(ApiError) as invalid:
        draft_endpoint(monkeypatch, lambda *_, **__: json.dumps(draft))({"brief": "Lydrum"})
    assert invalid.value.status_code == 502


def test_model_busy_and_unavailable_offline_capabilities_have_distinct_errors(monkeypatch):
    def busy(*_args, **_kwargs):
        raise ModelBusy()

    with pytest.raises(ApiError) as delayed:
        draft_endpoint(monkeypatch, busy)({"brief": "Lydrum"})
    assert delayed.value.status_code == 503
    result = draft_endpoint(monkeypatch, lambda *_, **__: '{"error":"Livevideo kræver internet."}')
    with pytest.raises(ApiError) as unsupported:
        result({"brief": "Vis livevideo"})
    assert unsupported.value.status_code == 422 and str(unsupported.value) == "Livevideo kræver internet."


@pytest.mark.parametrize(("configured", "expected"), [(512, 4096), (32768, code_tabs.MAX_CONTEXT_TOKENS)])
def test_draft_context_is_bounded_even_when_the_pc_model_uses_a_larger_context(monkeypatch, configured, expected):
    def generate(_settings, payload, *, purpose):
        assert payload["model"] == "qwen2.5-coder:7b"
        assert payload["options"]["num_ctx"] == expected
        assert payload["options"]["num_ctx"] > payload["options"]["num_predict"]
        return json.dumps(DRAFT)

    draft = draft_endpoint(monkeypatch, generate, model="qwen2.5-coder:7b", num_ctx=configured)
    result, _ = draft({"brief": "Et lydrum"})
    assert result == DRAFT


def test_known_inference_failure_keeps_its_specific_message(monkeypatch):
    message = "Svaret blev for langt. Bed om en kortere rapport."

    def stopped(*_args, **_kwargs):
        raise BotComputerError(502, message)

    draft = draft_endpoint(monkeypatch, stopped)
    with pytest.raises(ApiError) as incomplete:
        draft({"brief": "Lydrum"})
    assert incomplete.value.status_code == 502 and str(incomplete.value) == message
