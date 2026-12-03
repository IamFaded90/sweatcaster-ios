"""User-owned, editable preferences with provenance; no model-written permissions."""
from contextlib import closing, contextmanager
from datetime import datetime, timezone
from pathlib import Path
import re
import sqlite3

from sweatcaster.desktop_runtime import DesktopError


class PersonalMemory:
    def __init__(self, path):
        self.path = Path(path)

    @contextmanager
    def db(self):
        self.path.parent.mkdir(parents=True, exist_ok=True)
        with closing(sqlite3.connect(self.path, timeout=5)) as db, db:
            db.row_factory = sqlite3.Row
            db.execute("CREATE TABLE IF NOT EXISTS preference (id INTEGER PRIMARY KEY AUTOINCREMENT, text TEXT UNIQUE NOT NULL)")
            columns = {r[1] for r in db.execute("PRAGMA table_info(preference)")}
            for name, definition in (("source", "TEXT NOT NULL DEFAULT 'Tidligere gemt præference'"),
                                     ("updated", "TEXT NOT NULL DEFAULT ''"), ("previous", "TEXT NOT NULL DEFAULT ''")):
                if name not in columns:
                    db.execute(f"ALTER TABLE preference ADD COLUMN {name} {definition}")
            yield db

    def list(self):
        with self.db() as db:
            return {"memories": [dict(r) for r in db.execute("SELECT * FROM preference ORDER BY id")]}

    def action(self, body):
        action, key = body.get("action"), body.get("id")
        if action not in {"save", "edit", "remove"}:
            raise DesktopError("Vælg gem, ret eller glem.", 422)
        if action != "save" and (type(key) is not int or key < 1):
            raise DesktopError("Vælg en gemt præference.", 422)
        value = body.get("text", "")
        if action != "remove" and (not isinstance(value, str) or not 1 <= len(value.strip()) <= 500 or "\0" in value):
            raise DesktopError("Skriv præferencen med højst 500 tegn.", 422)
        stamp = datetime.now(timezone.utc).isoformat(timespec="seconds")
        with self.db() as db:
            if action != "save" and not db.execute("SELECT 1 FROM preference WHERE id=?", (key,)).fetchone():
                raise DesktopError("Præferencen findes ikke længere.", 404)
            if action == "remove":
                db.execute("DELETE FROM preference WHERE id=?", (key,))
            elif action == "edit":
                try:
                    db.execute("UPDATE preference SET previous=text,text=?,source=?,updated=? WHERE id=?",
                               (value.strip(), "Rettet af dig", stamp, key))
                except sqlite3.IntegrityError:
                    raise DesktopError("Denne præference er allerede gemt.", 409) from None
            else:
                if db.execute("SELECT count(*) FROM preference").fetchone()[0] >= 40:
                    raise DesktopError("Ret eller fjern en præference, før du tilføjer flere.", 422)
                db.execute("INSERT OR IGNORE INTO preference(text,source,updated) VALUES(?,?,?)",
                           (value.strip(), "Bedt om af dig", stamp))
        return self.list()

    def context(self):
        # Older versions are shown in the editor, never fed back as current facts.
        return [r["text"] for r in self.list()["memories"]]

    def route(self, message):
        if not isinstance(message, str):
            return None
        msg = message.strip()
        save = re.fullmatch(r"husk(?: lige)?(?:,? at)? (jeg (?:foretrækker|helst vil|gerne vil have svar|altid vil have)|min præference er) (.{1,450})", msg, re.I)
        edit = re.fullmatch(r"(?:ret|ændr) (?:min )?(?:præference|hukommelse) (?:nr\.? )?(\d+) (?:til|:) (.{1,500})", msg, re.I)
        forget = re.fullmatch(r"glem (?:min )?(?:præference|ønske|hukommelse) (?:nr\.? )?(\d+)[.! ]*", msg, re.I)
        if save:
            value = (save[1] + " " + save[2]).rstrip(".")
            self.action({"action": "save", "text": value})
            reply = "Jeg har gemt din præference. Du kan rette eller fjerne den under Min hukommelse."
        elif edit:
            self.action({"action": "edit", "id": int(edit[1]), "text": edit[2]})
            reply = "Rettet. Fremover bruger jeg den nye præference."
        elif forget:
            self.action({"action": "remove", "id": int(forget[1])})
            reply = "Præferencen er fjernet."
        elif re.fullmatch(r"(?:vis mine præferencer|hvad husker du om mig|vis min hukommelse)[?!. ]*", msg, re.I):
            reply = "\n".join(f"{r['id']}. {r['text']}" for r in self.list()["memories"]) or "Du har ingen gemte præferencer."
        else:
            return None
        return {"reply": reply, "memoryChanged": True}
