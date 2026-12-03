"""Persistent evidence, working notes and comparisons shared by Arian and a paired iPhone."""

from contextlib import closing, contextmanager
import hashlib
import json
from pathlib import Path
import sqlite3
from time import time
from uuid import UUID, uuid4


KINDS = {"note": "Note", "decision": "Beslutning", "task": "Næste skridt",
         "done": "Meldt udført", "draft": "Udkast"}
ROLES = {"requirements": "Krav", "offer": "Tilbud", "source": "Bilag"}
MAX_FILE = 8_000_000


class CaseError(Exception):
    def __init__(self, message, status=422):
        super().__init__(message)
        self.status = status


def field(value, limit, label):
    if not isinstance(value, str) or not value.strip() or "\0" in value or len(value.strip()) > limit:
        raise CaseError(f"Tjek feltet {label}. Brug højst {limit} tegn.")
    return value.strip()


def identifier(value):
    try:
        return UUID(str(value)).hex
    except (ValueError, AttributeError):
        raise CaseError("Ugyldig reference til sagen.") from None


def default_id(value):
    return identifier(value) if value is not None else uuid4().hex


class CaseStore:
    def __init__(self, root):
        self.path = Path(root) / "arian-cases" / "workspace.sqlite3"

    @contextmanager
    def db(self, *, write=False):
        self.path.parent.mkdir(parents=True, exist_ok=True)
        with closing(sqlite3.connect(self.path, timeout=8)) as db:
            db.row_factory = sqlite3.Row
            db.execute("PRAGMA foreign_keys=ON")
            db.executescript("""
                CREATE TABLE IF NOT EXISTS cases (
                    id TEXT PRIMARY KEY, title TEXT NOT NULL, updated REAL NOT NULL, shared INTEGER DEFAULT 0,
                    criteria TEXT DEFAULT '[]', report TEXT, generation INTEGER NOT NULL DEFAULT 0);
                CREATE UNIQUE INDEX IF NOT EXISTS case_names ON cases(title COLLATE NOCASE);
                CREATE TABLE IF NOT EXISTS entries (
                    id TEXT PRIMARY KEY, owner TEXT REFERENCES cases(id) ON DELETE CASCADE,
                    kind TEXT NOT NULL, body TEXT NOT NULL, created REAL NOT NULL, device TEXT NOT NULL);
                CREATE INDEX IF NOT EXISTS case_entries ON entries(owner, created);
                CREATE TABLE IF NOT EXISTS sources (
                    id TEXT PRIMARY KEY, owner TEXT REFERENCES cases(id) ON DELETE CASCADE,
                    name TEXT NOT NULL, role TEXT NOT NULL, mime TEXT NOT NULL, digest TEXT NOT NULL,
                    original BLOB NOT NULL, content TEXT NOT NULL, created REAL NOT NULL,
                    UNIQUE(owner, digest, role));
            """)
            db.execute("BEGIN IMMEDIATE" if write else "BEGIN")
            with db:
                yield db

    @staticmethod
    def exists(db, key, paired=False):
        row = db.execute("SELECT * FROM cases WHERE id=? AND (shared=1 OR ?=0)",
                         (identifier(key), bool(paired))).fetchone()
        if row is None:
            raise CaseError("Sagen findes ikke her eller er ikke delt med iPhone.", 404)
        return row

    def listing(self, *, paired=False):
        with self.db() as db:
            return {"cases": [dict(row) for row in db.execute(
                "SELECT id,title,updated,shared FROM cases WHERE shared=1 OR ?=0 ORDER BY updated DESC",
                (bool(paired),))]}

    def detail(self, key, *, paired=False):
        with self.db() as db:
            row = self.exists(db, key, paired)
            sources = [dict(s) for s in db.execute(
                "SELECT id,name,role,created FROM sources WHERE owner=? ORDER BY created", (row["id"],))]
            entries = [dict(e) for e in db.execute(
                "SELECT id,kind,body,device,created FROM entries WHERE owner=? ORDER BY created", (row["id"],))]
            report = json.loads(row["report"]) if row["report"] else None
            if report:
                report["outdated"] = report["generation"] != row["generation"]
            return dict(id=row["id"], title=row["title"], updated=row["updated"], shared=bool(row["shared"]),
                        generation=row["generation"], criteria=json.loads(row["criteria"]), sources=sources,
                        entries=entries, report=report)

    def create(self, title, request_id=None):
        title, key = field(title, 120, "sagsnavn"), default_id(request_id)
        with self.db(write=True) as db:
            hit = db.execute("SELECT id,title FROM cases WHERE id=? OR title=? COLLATE NOCASE", (key, title)).fetchall()
            if hit:
                if len(hit) != 1 or hit[0]["title"].casefold() != title.casefold():
                    raise CaseError("Dette sags-ID er allerede brugt.", 409)
                key = hit[0]["id"]
            else:
                db.execute("INSERT INTO cases(id,title,updated) VALUES(?,?,?)", (key, title, time()))
        return self.detail(key)

    def note(self, key, kind, body, request_id=None, paired=False):
        if kind not in KINDS:
            raise CaseError("Vælg en type til sagsnotatet.")
        value, note_id = field(body, 4000, "tekst"), default_id(request_id)
        device = "iPhone" if paired else "PC"
        with self.db(write=True) as db:
            owner = self.exists(db, key, paired)["id"]
            old = db.execute("SELECT owner,kind,body,device FROM entries WHERE id=?", (note_id,)).fetchone()
            if old and tuple(old) != (owner, kind, value, device):
                raise CaseError("Dette notat er allerede brugt med andet indhold.", 409)
            if not old:
                stamp = time()
                db.execute("INSERT INTO entries VALUES(?,?,?,?,?,?)", (note_id, owner, kind, value, stamp, device))
                db.execute("UPDATE cases SET updated=? WHERE id=?", (stamp, owner))
        return self.detail(key, paired=paired)

    def settings(self, key, *, share=None, criteria=None):
        with self.db(write=True) as db:
            row = self.exists(db, key)
            if share is not None:
                if not isinstance(share, bool):
                    raise CaseError("Vælg, om sagen skal vises på iPhone.")
                db.execute("UPDATE cases SET shared=?,updated=? WHERE id=?", (share, time(), row["id"]))
            if criteria is not None:
                if not isinstance(criteria, list) or not 1 <= len(criteria) <= 16:
                    raise CaseError("Skriv mellem 1 og 16 krav, ét på hver linje.")
                values = list(dict.fromkeys(field(v, 280, "krav") for v in criteria))
                data = json.dumps(values, ensure_ascii=False)
                if data != row["criteria"]:
                    db.execute("UPDATE cases SET criteria=?,generation=generation+1,updated=? WHERE id=?",
                               (data, time(), row["id"]))
        return self.detail(key)

    def add_source(self, key, name, data, mime, content, role):
        if role not in ROLES or not isinstance(data, bytes) or not 0 < len(data) <= MAX_FILE:
            raise CaseError("Vælg krav, tilbud eller bilag og en fil på højst 8 MB.")
        name, content = field(name, 225, "filnavn"), field(content, 32_000, "dokumenttekst")
        digest = hashlib.sha256(data).hexdigest()
        with self.db(write=True) as db:
            owner = self.exists(db, key)["id"]
            present = db.execute("SELECT 1 FROM sources WHERE owner=? AND digest=? AND role=?", (owner, digest, role)).fetchone()
            if not present:
                count = db.execute("SELECT COUNT(*) FROM sources WHERE owner=?", (owner,)).fetchone()[0]
                if count >= 24:
                    raise CaseError("Sagen indeholder 24 dokumenter. Fjern et bilag, før du tilføjer et nyt.")
                stamp = time()
                db.execute("INSERT INTO sources VALUES(?,?,?,?,?,?,?,?,?)",
                           (uuid4().hex, owner, name, role, mime, digest, data, content, stamp))
                db.execute("UPDATE cases SET generation=generation+1,updated=? WHERE id=?", (stamp, owner))
        return self.detail(key)

    def source(self, key, source_id, *, remove=False, text_only=False, paired=False):
        with self.db(write=remove) as db:
            owner = self.exists(db, key, paired)["id"]
            fields = "name,content" if text_only else "name,mime,original"
            row = db.execute("SELECT " + fields + " FROM sources WHERE id=? AND owner=?",
                             (identifier(source_id), owner)).fetchone()
            if row is None:
                raise CaseError("Dokumentet findes ikke længere i sagen.", 404)
            if remove:
                db.execute("DELETE FROM sources WHERE id=? AND owner=?", (identifier(source_id), owner))
                # A detached source must no longer appear in a stored report or on the phone.
                db.execute("UPDATE cases SET report=NULL,generation=generation+1,updated=? WHERE id=?", (time(), owner))
            return tuple(row)

    def save_report(self, key, report):
        with self.db(write=True) as db:
            row = self.exists(db, key)
            if row["generation"] != report["generation"]:
                raise CaseError("Sagens krav eller dokumenter blev ændret under læsningen. Kør sammenligningen igen.", 409)
            db.execute("UPDATE cases SET report=?,updated=? WHERE id=?", (json.dumps(report, ensure_ascii=False), time(), row["id"]))
        return self.detail(key)

    def remove(self, key):
        with self.db(write=True) as db:
            row = self.exists(db, key)
            db.execute("DELETE FROM cases WHERE id=?", (row["id"],))
        return self.listing()
