"""Durable, read-only watches. No model execution or remote messages from page contents."""
import hashlib
import json
import sqlite3
import threading
import time
from contextlib import closing
from pathlib import Path
from urllib.parse import urlsplit
from uuid import UUID, uuid4

from fastapi import APIRouter, Depends, Request, Response
from sweatcaster.dto import ApiError
from sweatcaster.searxng_search import _public_url
from sweatcaster.web_research import page_excerpt

APPLE_EPOCH = 978307200  # JSONEncoder/JSONDecoder default Date reference, not Unix time.


class WatchError(ValueError):
    pass


def identifier(raw):
    try:
        return str(UUID(str(raw)))
    except (ValueError, TypeError, AttributeError):
        raise WatchError("Ugyldigt overvågnings-id.") from None


def public_target(raw):
    if not isinstance(raw, str) or len(raw) > 1500 or not _public_url(raw):
        raise WatchError("Vælg en offentlig HTTPS-side.")
    parsed = urlsplit(raw)
    if parsed.scheme != "https" or parsed.port not in (None, 443) or "\\" in raw or any(c.isspace() for c in raw):
        raise WatchError("Vælg en offentlig HTTPS-side.")
    return raw


class AssistantWatches:
    def __init__(self, root, songs, *, fetch=page_excerpt, clock=time.time):
        self.root = Path(root) / "assistant-watches"
        self.root.mkdir(parents=True, exist_ok=True)
        self.database = self.root / "watches.sqlite3"
        self.songs, self.fetch, self.clock = songs, fetch, clock
        self.lock = threading.RLock()
        self.stopping = threading.Event()
        self.worker = None
        with self.connection() as db:
            db.executescript("""
                CREATE TABLE IF NOT EXISTS watches (
                    id TEXT PRIMARY KEY, owner TEXT NOT NULL, kind TEXT NOT NULL, target TEXT NOT NULL,
                    enabled INTEGER NOT NULL, terminal INTEGER NOT NULL DEFAULT 0,
                    signature TEXT, checked REAL, due REAL NOT NULL DEFAULT 0,
                    notice TEXT NOT NULL DEFAULT 'Afventer første kontrol', revision INTEGER NOT NULL DEFAULT 0);
                CREATE TABLE IF NOT EXISTS events (
                    id TEXT PRIMARY KEY, watch TEXT NOT NULL, owner TEXT NOT NULL, created REAL NOT NULL, message TEXT NOT NULL);
                CREATE TABLE IF NOT EXISTS removed (id TEXT PRIMARY KEY);
            """)

    def connection(self):
        # sqlite connection's context manager commits but does not close; closing is explicit below.
        return closing(sqlite3.connect(self.database, timeout=10, isolation_level=None))

    def put(self, key, value):
        if not isinstance(value, dict):
            raise WatchError("Ugyldig overvågning.")
        key, owner = identifier(key), identifier(value.get("owner"))
        if identifier(value.get("id")) != key or type(value.get("enabled")) is not bool:
            raise WatchError("Ugyldig overvågning.")
        kind = value.get("kind")
        if kind not in ("website", "song"):
            raise WatchError("Denne type overvågning understøttes ikke.")
        target = public_target(value.get("target")) if kind == "website" else identifier(value.get("target"))
        enabled = int(value["enabled"])
        with self.lock, self.connection() as db:
            if db.execute("SELECT 1 FROM removed WHERE id=?", (key,)).fetchone():
                raise WatchError("Overvågningen er fjernet. Opret en ny med et nyt id.")
            row = db.execute("SELECT owner, kind, target, enabled, terminal FROM watches WHERE id=?", (key,)).fetchone()
            if row:
                if tuple(row[:3]) != (owner, kind, target):
                    raise WatchError("Dette id tilhører en anden overvågning.")
                # A stale phone sync must never restart a completed one-shot watcher.
                if value.get("createOnly") is not True and not row[4] and row[3] != enabled:
                    db.execute("UPDATE watches SET enabled=?, revision=revision+1, due=0 WHERE id=?", (enabled, key))
            else:
                if db.execute("SELECT COUNT(*) FROM watches").fetchone()[0] >= 100:
                    raise WatchError("Fjern en overvågning før du tilføjer flere.")
                db.execute("INSERT INTO watches (id,owner,kind,target,enabled) VALUES (?,?,?,?,?)", (key, owner, kind, target, enabled))
        return {"saved": True}

    def remove(self, key):
        with self.lock, self.connection() as db:
            key = identifier(key)
            db.execute("BEGIN IMMEDIATE")
            try:
                db.execute("INSERT OR IGNORE INTO removed (id) VALUES (?)", (key,))
                db.execute("DELETE FROM watches WHERE id=?", (key,))
                db.execute("COMMIT")
            except Exception:
                db.execute("ROLLBACK")
                raise
        return {"removed": True}

    def snapshot(self):
        with self.lock, self.connection() as db:
            watches = [dict(id=r[0], notice=r[1], checked=None if r[2] is None else r[2]-APPLE_EPOCH, enabled=bool(r[3]), terminal=bool(r[4]))
                       for r in db.execute("SELECT id,notice,checked,enabled,terminal FROM watches ORDER BY rowid DESC")]
            events = [dict(id=r[0], watch=r[1], owner=r[2], created=r[3]-APPLE_EPOCH, message=r[4], notified=False, read=False)
                      for r in db.execute("SELECT id,watch,owner,created,message FROM events ORDER BY rowid DESC LIMIT 200")]
        return {"watches": watches, "events": list(reversed(events))}

    def work_once(self):
        with self.lock, self.connection() as db:
            rows = db.execute("SELECT id,owner,kind,target,signature,revision FROM watches WHERE enabled=1 AND due<=?", (self.clock(),)).fetchall()
        for key, owner, kind, target, previous, revision in rows:
            if self.stopping.is_set():
                return
            signature, message, terminal = previous, None, False
            try:
                if kind == "website":
                    text = self.fetch(target)  # Public DNS pinned, size/time bounded; no scripts, credentials or redirects.
                    if not isinstance(text, str) or not text.strip():
                        raise WatchError("Siden kunne ikke læses. Tidligere måling er bevaret.")
                    normalized = " ".join(text.split())[:12000]
                    signature = hashlib.sha256(normalized.encode()).hexdigest()
                    if previous is not None and signature != previous:
                        message = "Det læsbare uddrag fra " + urlsplit(target).hostname + " er ændret."
                    notice = "Ændring fundet" if message else "Første måling gemt" if previous is None else "Ingen ny ændring"
                else:
                    job = self.songs.load(target)
                    if job["state"] == "completed":
                        self.songs.checked_wave(self.songs.folder(target) / "song.wav")
                        signature, terminal = "completed", True
                        message = "Sangen er klar. Lydfilen er kontrolleret."
                        notice = message
                    elif job["state"] in ("failed", "cancelled", "stopped"):
                        signature, terminal = "failed", True
                        message = notice = "Sangjobbet stoppede uden et færdigt resultat."
                    else:
                        notice = "Venter på det eksisterende sangjob."
            except Exception:
                # Error strings can contain URLs, tokens or filesystem paths; use a bounded user-facing notice.
                signature, message, terminal = previous, None, False
                notice = "Kontrollen mislykkedes. Tidligere måling er bevaret; prøver igen senere."
            now = self.clock()
            with self.lock, self.connection() as db:
                db.execute("BEGIN IMMEDIATE")
                try:
                    changed = db.execute("UPDATE watches SET signature=?,checked=?,due=?,notice=?,enabled=?,terminal=?,revision=revision+1 WHERE id=? AND enabled=1 AND revision=?",
                                         (signature, now, now + (60 if kind == "song" else 900), notice, int(not terminal), int(terminal), key, revision)).rowcount
                    if changed and message:
                        db.execute("INSERT INTO events (id,watch,owner,created,message) VALUES (?,?,?,?,?)", (str(uuid4()), key, owner, now, message))
                        db.execute("DELETE FROM events WHERE id NOT IN (SELECT id FROM events ORDER BY rowid DESC LIMIT 200)")
                    db.execute("COMMIT")
                except Exception:
                    db.execute("ROLLBACK")
                    raise

    def start(self):
        if self.worker and self.worker.is_alive():
            return
        self.stopping.clear()
        def run():
            while not self.stopping.is_set():
                try:
                    self.work_once()
                except Exception:
                    pass  # A transient database error must not kill the worker.
                self.stopping.wait(30)
        self.worker = threading.Thread(target=run, name="assistant-watches", daemon=True)
        self.worker.start()

    def stop(self):
        self.stopping.set()
        if self.worker:
            self.worker.join(timeout=9)


def register_assistant_watches(app, settings, authorize, songs):
    service = AssistantWatches(settings.output_root, songs)
    def paired(request: Request, response: Response):
        authorize(request, settings)
        response.headers["Cache-Control"] = "no-store"
    router = APIRouter(prefix="/api/modules/v1/assistant-watches", dependencies=[Depends(paired)], include_in_schema=False)

    @router.get("")
    def snapshot():
        return service.snapshot()

    @router.put("/{key}")
    async def put(key: str, request: Request):
        data = bytearray()
        async for chunk in request.stream():
            data.extend(chunk)
            if len(data) > 5000:
                raise ApiError(422, "INVALID_INPUT", "Overvågningen er for stor.")
        try:
            return service.put(key, json.loads(data))
        except (ValueError, TypeError, RecursionError):
            raise ApiError(422, "INVALID_INPUT", "Vælg en gyldig offentlig HTTPS-side eller et sangjob.") from None

    @router.put("/{key}/remove")
    def remove(key: str):
        try:
            return service.remove(key)
        except WatchError as exc:
            raise ApiError(422, "INVALID_INPUT", str(exc)) from exc

    app.include_router(router)
    return service
