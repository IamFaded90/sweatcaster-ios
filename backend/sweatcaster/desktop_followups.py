"""Explicit, scoped Gmail follow-ups. No sending; the case is the durable inbox."""
from contextlib import closing, contextmanager
import json
import sqlite3
from pathlib import Path
from threading import Event, Lock, Thread
import time
from uuid import uuid4, uuid5, NAMESPACE_URL

from sweatcaster.desktop_runtime import DesktopError


class FollowUps:
    def __init__(self, directory, cases, *, clock=time.time):
        self.path = Path(directory) / "arian-followups.sqlite3"
        self.cases, self.clock = cases, clock
        self.lock, self.closed, self.wake = Lock(), Event(), Event()
        self.thread = None

    @contextmanager
    def db(self):
        self.path.parent.mkdir(parents=True, exist_ok=True)
        with closing(sqlite3.connect(self.path, timeout=5)) as db, db:
            db.row_factory = sqlite3.Row
            db.execute("""CREATE TABLE IF NOT EXISTS watches(
                id TEXT PRIMARY KEY, case_id TEXT NOT NULL, query TEXT NOT NULL, enabled INTEGER NOT NULL,
                next REAL NOT NULL, checked REAL, seen TEXT NOT NULL, baseline INTEGER NOT NULL,
                detail TEXT NOT NULL, failures INTEGER NOT NULL DEFAULT 0)""")
            yield db

    def list(self):
        with self.db() as db:
            rows = [dict(r) for r in db.execute("SELECT * FROM watches ORDER BY rowid DESC")]
        return {"watches": [{k: v for k, v in row.items() if k != "seen"} for row in rows]}

    def action(self, body):
        action, key = body.get("action"), body.get("id")
        if action == "create":
            query, case = body.get("query"), body.get("caseId")
            if not isinstance(query, str) or not 1 <= len(query.strip()) <= 160:
                raise DesktopError("Skriv en afgrænset Gmail-søgning, fx from:værksted@example.dk subject:tilbud.", 422)
            self.cases.get(case)
            with self.db() as db:
                if db.execute("SELECT count(*) FROM watches").fetchone()[0] >= 12:
                    raise DesktopError("Fjern en opfølgning, før du tilføjer flere.")
                key = uuid4().hex
                db.execute("INSERT INTO watches(id,case_id,query,enabled,next,seen,baseline,detail) VALUES(?,?,?,1,?,'[]',0,?)",
                           (key, case, query.strip(), self.clock(), "Registrerer eksisterende mails. Derefter følges nye svar hver femte minut, mens PC’en kører."))
        elif action in {"pause", "resume", "remove", "check"}:
            with self.db() as db:
                hit = db.execute("SELECT 1 FROM watches WHERE id=?", (str(key),)).fetchone()
                if not hit:
                    raise DesktopError("Opfølgningen findes ikke.", 404)
                if action == "remove":
                    db.execute("DELETE FROM watches WHERE id=?", (key,))
                else:
                    db.execute("UPDATE watches SET enabled=?,next=?,detail=? WHERE id=?",
                               (int(action != "pause"), self.clock(), "Sat på pause." if action == "pause" else "Kontrollerer ved næste gennemgang.", key))
        else:
            raise DesktopError("Vælg en opfølgning.", 422)
        self.wake.set()
        return self.list()

    def start_worker(self):
        if self.thread:
            return
        self.thread = Thread(target=self._worker, name="fadedai-followups", daemon=True)
        self.thread.start()

    def close(self):
        self.closed.set()
        self.wake.set()

    def _worker(self):
        while not self.closed.is_set():
            try:
                self.tick()
            except Exception:
                pass
            self.wake.wait(20)
            self.wake.clear()

    def tick(self):
        if not self.lock.acquire(blocking=False):
            return
        try:
            with self.db() as db:
                due = [dict(r) for r in db.execute("SELECT * FROM watches WHERE enabled=1 AND next<=?", (self.clock(),))]
            for row in due:
                if self.closed.is_set():
                    break
                try:
                    self._check(row)
                except Exception as error:
                    failures = row["failures"] + 1
                    detail = str(error)[:250] if isinstance(error, DesktopError) else "Kunne ikke afslutte kontrollen. Den prøves igen senere."
                    with self.db() as db:
                        db.execute("UPDATE watches SET next=?,failures=?,detail=? WHERE id=? AND enabled=1",
                                   (self.clock() + min(1800, 60 * 2 ** min(failures, 5)), failures, detail, row["id"]))
        finally:
            self.lock.release()

    def _enabled(self, key):
        with self.db() as db:
            return bool(db.execute("SELECT 1 FROM watches WHERE id=? AND enabled=1", (key,)).fetchone())

    def _check(self, row):
        key, case = row["id"], row["case_id"]
        result = self.cases.action({"action": "mailSearch", "caseId": case, "query": row["query"]})
        ids = list(dict.fromkeys(r["id"] for r in result.get("messages", []) if isinstance(r, dict) and isinstance(r.get("id"), str)))
        seen = json.loads(row["seen"])
        added = offers = 0
        if not row["baseline"]:
            seen = ids[:2000]
            detail = "Udgangspunkt gemt. Nye mails gemmes som bilag. Kun genkendte tilbud med pris sammenholdes med dine krav."
        else:
            for mid in reversed([mid for mid in ids if mid not in seen][:8]):
                if self.closed.is_set() or not self._enabled(key):
                    return
                saved = self.cases.action({"action": "attachMail", "caseId": case, "messageID": mid, "role": "auto"})
                note = "En ny mail er gemt som bilag. Jeg kunne ikke sikkert genkende et nyt tilbud med pris."
                if saved.get("attachedRole") == "offer":
                    offers += 1
                    if saved.get("criteria"):
                        self.cases.compare(case)
                        note = "Muligt tilbud med pris. Se sammenligningen med dine krav og tjek originalen."
                    else:
                        note = "Muligt tilbud med pris. Tilføj krav i sagen for at få en sammenligning."
                self.cases.store.note(case, "note", note, uuid5(NAMESPACE_URL, "faded-followup:" + key + ":" + mid).hex)
                seen.append(mid)
                # Save each processed mail before looking at the next. Retry is idempotent after a crash.
                with self.db() as db:
                    db.execute("UPDATE watches SET seen=? WHERE id=?", (json.dumps(seen[-2000:]), key))
                added += 1
            detail = "Kontrolleret. Ingen nye svar i den valgte søgning."
            if added:
                detail = (f"{added} nye svar" if added > 1 else "1 nyt svar") + " i sagen."
                detail += f" Mulige tilbud med pris · {offers}. Øvrige bilag · {added - offers}."
        with self.db() as db:
            db.execute("UPDATE watches SET seen=?,baseline=1,checked=?,next=?,failures=0,detail=? WHERE id=? AND enabled=1",
                       (json.dumps(seen[-2000:]), self.clock(), self.clock() + 300, detail, key))
