"""Paired chat only. Never accept client-supplied tags or remote models."""
import hashlib
import re
from urllib.parse import urlsplit

import requests

def _get(client, origin, path, tag=None):
    response = client.request("GET" if tag is None else "POST", origin + "/api/" + path,
                              json=None if tag is None else {"model": tag},
                              timeout=(2, 5), allow_redirects=False)
    if response.status_code != 200:
        raise ValueError("Ollama metadata unavailable")
    return response.json()


def choices(origin, known, labels, only=None):
    url = urlsplit(origin)
    if url.scheme != "http" or url.hostname not in ("localhost", "127.0.0.1", "::1") or url.username or url.path.strip("/") or url.query or url.fragment:
        raise ValueError("Expected local Ollama")
    origin = origin.rstrip("/")
    ids = {tag: key for key, tag in known.items() if key not in ("moondream-18", "qwen3-vl-4b")}
    with requests.Session() as client:
        client.trust_env = False
        installed = _get(client, origin, "tags")["models"]
        loaded = set()
        if not only:
            try:
                loaded = {m["name"] for m in _get(client, origin, "ps")["models"]}
            except (ValueError, KeyError, requests.RequestException):
                pass
        seen = set()
        for row in installed:
            tag = row.get("name", "")
            # Ollama interprets :local as a source selector, potentially resolving a different :latest model.
            if tag.lower().endswith(":local") or not re.fullmatch(r"[a-zA-Z0-9_][a-zA-Z0-9_./:-]{0,255}", tag) or ".." in tag or tag in seen:
                continue
            seen.add(tag)
            if row.get("remote_host") or row.get("remote_model") or tag.lower().endswith((":cloud", "-cloud")):
                continue
            key = ids.get(tag) or "ollama-" + hashlib.sha256(tag.encode()).hexdigest()[:32]
            if only and key != only:
                continue
            try:
                info = _get(client, origin, "show", tag)
            except (ValueError, requests.RequestException):
                continue
            if info.get("remote_host") or info.get("remote_model"):
                continue
            features = info.get("capabilities") or []
            if "completion" not in features:
                continue
            caps = ["chat", "text"] + [f for f in ("vision","tools","thinking","audio") if f in features]
            yield tag, dict(id=key, label=labels.get(key, tag), available=True, loaded=tag in loaded,
                            capabilities=caps, size_bytes=row.get("size"))


def resolve(origin, key):
    from sweatcaster.model_ids import MODEL_TAGS, MODEL_LABELS
    from sweatcaster.dto import ApiError
    try:
        for tag, entry in choices(origin, MODEL_TAGS, MODEL_LABELS, only=key):
            if entry["id"] == key:
                return tag, entry
    except (ValueError, KeyError, requests.RequestException):
        pass
    raise ApiError(503, "NOT_READY", "Den valgte lokale model er ikke klar. Opdater listen.")
