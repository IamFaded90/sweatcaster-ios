"""Reopen local FadedAI work without reviving an engine job or authorisation."""

from contextlib import closing
from copy import deepcopy
from dataclasses import dataclass
import json
import math
from pathlib import Path
import re
import sqlite3
import stat
from threading import RLock
import time
from urllib.parse import urlsplit
from uuid import UUID

from sweatcaster.desktop_runtime import DesktopError


_MEDIA = {"image": ("png", "image/png"), "video": ("mp4", "video/mp4"), "song": ("wav", "audio/wav")}
_TITLES = {"image": "Billedstudie", "video": "Videostudie", "song": "Sangstudie", "research": "Webresearch"}
_ACTIVE = {"queued", "working"}
_STATES = _ACTIVE | {"ready", "failed", "cancelled", "needsInput", "interrupted"}
_KEY = re.compile(r"[A-Za-z0-9_-]{1,80}\Z")
_STRING_SETTINGS = {"prompt": 2000, "model": 128, "mode": 80, "lyrics": 6000, "language": 24, "title": 100}
_BOOL_SETTINGS = ("preserveRecordedVocal", "instrumental", "preview")
_INTERRUPTED = "Denne opgave var i gang, da appen lukkede. Åbn den for at se indstillingerne."
_COLUMNS = "id, kind, title, state, detail, created, updated, progress, recipe, result"


def _uuid(value):
    try:
        return isinstance(value, str) and str(UUID(value)) == value
    except ValueError:
        return False


def _key(value):
    return isinstance(value, str) and _KEY.fullmatch(value) is not None


def _limited_text(value, size, fallback=""):
    return value[:size] if isinstance(value, str) and value else fallback


def _recipe(kind, body):
    if not isinstance(body, dict):
        return None
    settings = {"kind": kind}
    for field, size in _STRING_SETTINGS.items():
        value = body.get(field)
        if isinstance(value, str) and len(value) <= size and "\x00" not in value:
            settings[field] = value
    for field in _BOOL_SETTINGS:
        value = body.get(field)
        if type(value) is bool:
            settings[field] = value
    seconds = body.get("seconds")
    if type(seconds) in (float, int) and 0 < seconds <= 600:
        settings["seconds"] = seconds
    song_mode = body.get("songMode")
    if kind == "song" and song_mode in ("new", "remix", "inspiration"):
        settings["songMode"] = song_mode
    refs = body.get("references")
    if isinstance(refs, list) and len(refs) <= 2 and all(_key(key) for key in refs):
        settings["references"] = list(refs)
    return settings


def _sources(value):
    if not isinstance(value, list):
        return []
    sources = []
    for row in value[:5]:
        if not isinstance(row, dict):
            continue
        url = row.get("url")
        if not isinstance(url, str) or len(url) > 1500 or not url.isprintable() or any(char.isspace() for char in url):
            continue
        try:
            parts = urlsplit(url)
        except ValueError:
            continue
        if parts.scheme in ("https", "http") and parts.hostname and not (parts.username or parts.password):
            sources.append({"url": url, "title": _limited_text(row.get("title"), 160, parts.hostname)})
    return sources


def _result(kind, key, value):
    if not isinstance(value, dict):
        return None
    if kind == "research":
        text = _limited_text(value.get("text"), 3200)
        return {"text": text, "sources": _sources(value.get("sources"))} if text else None
    extension, mime = _MEDIA[kind]
    url = "/api/desktop/media/" + key
    if value.get("url") == url and value.get("mime") == mime:
        return {"url": url, "name": f"FadedAI-{key[:8]}.{extension}", "mime": mime}
    return None


@dataclass(frozen=True)
class _Approval:
    proposal: dict
    alive: object


class DesktopContinue:
    def __init__(self, state_dir, attachment=None, clock=time.time):
        self.state_dir = Path(state_dir)
        self.database = self.state_dir / "continue.sqlite3"
        self.attachment = attachment
        self.clock = clock
        self.lock = RLock()
        self.pending = {}
        self.initialized = False
        self.problem = ""
        if self.database.is_file():
            try:
                self._initialize()
            except (OSError, sqlite3.Error):
                self.problem = "Fortsæt kan ikke åbne det lokale projektbibliotek lige nu."

    def _initialize(self):
        with self.lock:
            if self.initialized:
                return
            self.state_dir.mkdir(parents=True, exist_ok=True)
            with closing(self._connect()) as db, db:
                db.execute("""
                    CREATE TABLE IF NOT EXISTS projects (
                        id TEXT PRIMARY KEY, kind TEXT NOT NULL, title TEXT NOT NULL, state TEXT NOT NULL,
                        detail TEXT NOT NULL, created REAL NOT NULL, updated REAL NOT NULL,
                        progress INTEGER, recipe TEXT, result TEXT
                    )
                """)
                db.execute("CREATE INDEX IF NOT EXISTS projects_recent ON projects(updated DESC, id)")
                db.execute("""
                    UPDATE projects SET state = 'interrupted', detail = ?, progress = NULL
                    WHERE state IN ('queued', 'working')
                """, (_INTERRUPTED,))
            self.initialized = True

    def _connect(self):
        db = sqlite3.connect(self.database, timeout=5)
        db.row_factory = sqlite3.Row
        return db

    def record(self, job, body=None, *, restored=False):
        kind = job.get("kind")
        key = job.get("id")
        state = job.get("state")
        if job.get("private") or not isinstance(kind, str) or kind not in _TITLES or not _uuid(key):
            return
        if not isinstance(state, str) or state not in _STATES:
            return
        timestamp = self.clock()
        created = job.get("createdAt", timestamp)
        if type(created) not in (int, float) or not math.isfinite(created):
            created = timestamp
        if restored:
            timestamp = created
        recipe = _recipe(kind, body)
        result = _result(kind, key, job.get("result")) if state == "ready" else None
        progress = job.get("progress")
        if type(progress) is not int or not 0 <= progress <= 100:
            progress = None
        title = _limited_text(job.get("title"), 120, _TITLES[kind])
        detail = _limited_text(job.get("detail"), 500)
        self._initialize()
        with self.lock, closing(self._connect()) as db, db:
            previous = db.execute("SELECT kind, state, title, detail, progress, recipe, result, updated FROM projects WHERE id = ?",
                                  (key,)).fetchone()
            recipe_json = json.dumps(recipe, ensure_ascii=False) if recipe is not None else None
            result_json = json.dumps(result, ensure_ascii=False) if result is not None else None
            if previous:
                # The start receipt can arrive after a fast worker has already stored the result.
                if previous["kind"] != kind:
                    return
                if restored:
                    if previous["state"] == "ready":
                        return
                    timestamp = previous["updated"]
                if previous["state"] not in _ACTIVE and state in _ACTIVE:
                    if previous["recipe"] is None and recipe_json:
                        db.execute("UPDATE projects SET recipe = ? WHERE id = ?", (recipe_json, key))
                    return
                recipe_json = recipe_json or previous["recipe"]
                if (state, title, detail, progress, recipe_json, result_json) == (
                    previous["state"], previous["title"], previous["detail"], previous["progress"],
                    previous["recipe"], previous["result"],
                ):
                    return
            db.execute("""
                INSERT INTO projects (id, kind, title, state, detail, created, updated, progress, recipe, result)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT(id) DO UPDATE SET title=excluded.title, state=excluded.state,
                    detail=excluded.detail, updated=excluded.updated, progress=excluded.progress,
                    recipe=excluded.recipe, result=excluded.result
            """, (key, kind, title, state, detail, created, timestamp, progress, recipe_json, result_json))

    def _media_available(self, key, name):
        parent = self.state_dir / "results"
        path = parent / key / name
        try:
            for directory in (parent, path.parent):
                attributes = directory.lstat()
                if not stat.S_ISDIR(attributes.st_mode) or self._reparse(attributes):
                    return False
            attributes = path.lstat()
            return stat.S_ISREG(attributes.st_mode) and not self._reparse(attributes) and attributes.st_size > 0
        except OSError:
            return False

    @staticmethod
    def _reparse(attributes):
        return getattr(attributes, "st_file_attributes", 0) & stat.FILE_ATTRIBUTE_REPARSE_POINT

    def _attach(self, key):
        if self.attachment is None:
            return None
        try:
            row = self.attachment(key)
        except (DesktopError, OSError, ValueError):
            return None
        return row if isinstance(row, dict) and row.get("id") == key else None

    def _project(self, row):
        recipe = json.loads(row["recipe"]) if row["recipe"] else {}
        result = json.loads(row["result"]) if row["result"] else None
        media_missing = bool(result and row["kind"] in _MEDIA and not self._media_available(row["id"], result["name"]))
        inputs, missing = [], []
        for key in recipe.get("references", []):
            if reference := self._attach(key):
                inputs.append(reference)
            else:
                missing.append(key)
        return {
            "id": row["id"], "kind": row["kind"], "title": row["title"], "state": row["state"],
            "detail": row["detail"], "createdAt": row["created"], "updatedAt": row["updated"],
            "progress": row["progress"], "request": recipe, "result": None if media_missing else result,
            "attachments": inputs, "missingReferences": missing, "missingResult": media_missing,
        }

    def listing(self, limit=24, offset=0):
        if type(limit) is not int or not 1 <= limit <= 48 or type(offset) is not int or not 0 <= offset <= 1_000_000:
            raise DesktopError("Vælg en gyldig side i Fortsæt.", 422)
        if not self.initialized:
            return {"projects": [], "more": False, "approvals": self.approvals(), "notice": self.problem}
        with closing(self._connect()) as db:
            rows = db.execute(
                f"SELECT {_COLUMNS} FROM projects ORDER BY updated DESC, id LIMIT ? OFFSET ?", (limit + 1, offset),
            ).fetchall()
        return {"projects": [self._project(row) for row in rows[:limit]], "more": len(rows) > limit,
                "approvals": self.approvals()}

    def open(self, key):
        if not _uuid(key) or not self.initialized:
            raise DesktopError("Opgaven blev ikke fundet i Fortsæt.", 404)
        with closing(self._connect()) as db:
            row = db.execute(f"SELECT {_COLUMNS} FROM projects WHERE id = ?", (key,)).fetchone()
        if row is None:
            raise DesktopError("Opgaven blev ikke fundet i Fortsæt.", 404)
        return self._project(row)

    def remove(self, key):
        if _uuid(key) and self.initialized:
            with self.lock, closing(self._connect()) as db, db:
                db.execute("DELETE FROM projects WHERE id = ?", (key,))

    def remember_approval(self, proposal, alive=None):
        if not isinstance(proposal, dict) or not _key(proposal.get("id")) or not callable(alive):
            return
        fields = ("id", "title", "detail", "action")
        item = {key: _limited_text(proposal[key], 400) for key in fields if isinstance(proposal.get(key), str)}
        with self.lock:
            if len(self.pending) >= 30:
                self.pending.pop(next(iter(self.pending)))
            self.pending[item["id"]] = _Approval(item, alive)

    def forget_approval(self, key):
        if isinstance(key, str):
            with self.lock:
                self.pending.pop(key, None)

    def approvals(self):
        with self.lock:
            pending = list(self.pending.items())
        valid = []
        for key, entry in reversed(pending):
            try:
                live = entry.alive(key)
            except (DesktopError, OSError, ValueError):
                live = False
            with self.lock:
                if self.pending.get(key) is not entry:
                    continue
                if live:
                    valid.append(deepcopy(entry.proposal))
                else:
                    self.pending.pop(key)
        return valid
