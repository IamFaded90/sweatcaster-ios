"""Transfer a confirmed Windows agenda item to one paired iPhone via its existing PC service."""

from contextlib import contextmanager
from datetime import datetime, timezone
import json
from pathlib import Path
import sqlite3
from uuid import UUID

from fastapi import APIRouter, Depends, Request, Response
from sweatcaster.dto import ApiError


PENDING = "Venter på iPhone. Åbn FadedAI med forbindelse til denne PC."
SETUP = "Venter på iPhone. Vælg Modtag fra denne PC under Forbindelser → Apple og iPhone."
TRANSFERRED = "Modtageren blev skiftet under leveringen. Tjek den tidligere iPhones kalender eller påmindelser."
RECEIPTS = {
    "conflict": ("needsReview", "Der er en anden aftale i tidsrummet. Gennemgå overlappet på din iPhone under Apple og iPhone."),
    "matched": ("saved", "Oprettet og kontrolleret på din iPhone."),
    "writeOnly": ("saved", "Kalender har gemt aftalen. FadedAI har kun skriveadgang."),
    "unverified": ("needsReview", "iPhone kunne ikke bekræfte resultatet. Tjek Kalender eller Påmindelser."),
    "interrupted": ("needsReview", "Leveringen blev afbrudt. Tjek Kalender eller Påmindelser, før du prøver igen."),
    "permission": ("failed", "Giv FadedAI adgang i iPhone-indstillinger, og bed Arian sende en ny anmodning."),
    "expired": ("failed", "Tidspunktet er passeret. Vælg et nyt tidspunkt."),
    "missingCalendar": ("failed", "Vælg en standardkalender eller liste på din iPhone, og prøv igen."),
}


def invalid(message):
    return ApiError(422, "INVALID_INPUT", message)


def identifier(value):
    try:
        return str(UUID(value))
    except (ValueError, AttributeError, TypeError):
        raise invalid("Ugyldigt id til telefonens kalender eller påmindelser.") from None


def field(value, maximum):
    if not isinstance(value, str) or not value.strip() or len(value) > maximum or any(ord(char) < 32 for char in value):
        raise invalid("Kontrollér titel og sted i forslaget.")
    return value.strip()


def instant(value):
    try:
        stamp = datetime.fromisoformat(value)
        if stamp.tzinfo is None:
            raise ValueError()
        return stamp.astimezone(timezone.utc).isoformat(timespec="seconds").replace("+00:00", "Z")
    except (ValueError, TypeError, OverflowError):
        raise invalid("Vælg et gyldigt tidspunkt med tidszone.") from None


class PhoneAgenda:
    def __init__(self, output):
        self.path = Path(output) / "phone-agenda" / "delivery.sqlite3"

    @contextmanager
    def db(self):
        self.path.parent.mkdir(parents=True, exist_ok=True)
        connection = sqlite3.connect(self.path, timeout=5)
        connection.row_factory = sqlite3.Row
        try:
            with connection:
                # Claim-before-write and acknowledgements must survive retries and concurrent workers.
                connection.execute("BEGIN IMMEDIATE")
                connection.execute("CREATE TABLE IF NOT EXISTS receiver (slot INTEGER PRIMARY KEY CHECK(slot=1), device TEXT NOT NULL)")
                connection.execute("""CREATE TABLE IF NOT EXISTS agenda
                    (id TEXT PRIMARY KEY, payload TEXT NOT NULL, owner TEXT, state TEXT NOT NULL,
                     receipt TEXT, created TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP)""")
                yield connection
        finally:
            connection.close()

    @staticmethod
    def receiver(db):
        row = db.execute("SELECT device FROM receiver WHERE slot=1").fetchone()
        return row[0] if row else None

    @staticmethod
    def item(row, ready):
        receipt = row["receipt"]
        if receipt == "changedDevice":
            detail = TRANSFERRED
        elif receipt in RECEIPTS:
            detail = RECEIPTS[receipt][1]
        else:
            detail = PENDING if ready else SETUP
        return dict(json.loads(row["payload"]), state=row["state"], detail=detail,
                    allowOverlap=receipt in ("approvedOverlap", "applyingOverlap"))

    @staticmethod
    def find(db, key):
        row = db.execute("SELECT * FROM agenda WHERE id=?", (identifier(key),)).fetchone()
        if not row:
            raise ApiError(404, "NOT_FOUND", "Kunne ikke finde overførslen.")
        return row

    def get(self, key=None):
        if key is None and not self.path.exists():
            return {"receiverReady": False, "items": []}
        with self.db() as db:
            ready = bool(self.receiver(db))
            if key is not None:
                return self.item(self.find(db, key), ready)
            rows = db.execute("SELECT * FROM agenda ORDER BY rowid DESC LIMIT 50")
            return {"receiverReady": ready, "items": [self.item(row, ready) for row in rows]}

    def enqueue(self, body):
        if set(body) - {"id", "kind", "title", "start", "end", "location"}:
            raise invalid("Forslaget indeholder ukendte felter.")
        key, kind, title = identifier(body.get("id")), body.get("kind"), field(body.get("title"), 120)
        start = instant(body["start"]) if body.get("start") is not None else None
        end = instant(body["end"]) if body.get("end") is not None else None
        location = field(body["location"], 240) if body.get("location") not in ("", None) else ""
        if kind not in ("reminder", "event") or (kind == "reminder" and (end or location)) or (
                kind == "event" and (not start or not end or end <= start)):
            raise invalid("Aftaler kræver start og slut. Påmindelser kan have ét tidspunkt.")
        payload = json.dumps(dict(id=key, kind=kind, title=title, start=start, end=end, location=location), ensure_ascii=False)
        with self.db() as db:
            previous = db.execute("SELECT * FROM agenda WHERE id=?", (key,)).fetchone()
            if previous:
                if payload != previous["payload"]:
                    raise ApiError(409, "CONFLICT", "Dette id tilhører allerede et andet forslag.")
                return self.item(previous, bool(self.receiver(db)))
            if start and datetime.fromisoformat(start) <= datetime.now(timezone.utc):
                raise invalid("Vælg et tidspunkt frem i tiden.")
            if db.execute("SELECT COUNT(*) FROM agenda WHERE state='pending'").fetchone()[0] >= 128:
                raise ApiError(409, "CONFLICT", "Køen er fuld. Åbn FadedAI på din iPhone.")
            db.execute("INSERT INTO agenda(id,payload,state) VALUES(?,?,'pending')", (key, payload))
            return self.item(self.find(db, key), bool(self.receiver(db)))

    def bind(self, body):
        device, action = identifier(body.get("device")), body.get("action")
        if action not in ("enable", "replace", "disable"):
            raise invalid("Vælg en modtager til overførslerne.")
        with self.db() as db:
            active = self.receiver(db)
            if active and active != device and action != "replace":
                raise ApiError(409, "CONFLICT", "Der er valgt en anden iPhone til denne PC.")
            target = None if action == "disable" else device
            if target != active:
                db.execute("UPDATE agenda SET state='needsReview',receipt='changedDevice' WHERE state='pending' AND owner IS NOT NULL")
                db.execute("DELETE FROM receiver")
                if target:
                    db.execute("INSERT INTO receiver VALUES(1,?)", (target,))
            return {"enabled": target == device}

    def next(self, body):
        device = identifier(body.get("device"))
        with self.db() as db:
            if self.receiver(db) != device:
                return {"enabled": False, "item": None}
            row = db.execute("SELECT * FROM agenda WHERE state='pending' AND (owner IS NULL OR owner=?) ORDER BY rowid LIMIT 1", (device,)).fetchone()
            return {"enabled": True, "item": self.item(row, True) if row else None}

    def begin(self, key, body):
        device = identifier(body.get("device"))
        with self.db() as db:
            row = self.find(db, key)
            if self.receiver(db) != device or row["state"] != "pending" or row["owner"] not in (None, device):
                raise ApiError(409, "CONFLICT", "Leveringen er ikke aktiv på denne iPhone.")
            allow = row["receipt"] == "approvedOverlap"
            db.execute("UPDATE agenda SET owner=?, receipt=? WHERE id=?", (device, "applyingOverlap" if allow else row["receipt"], row["id"]))
            return {"first": row["owner"] is None or allow}

    def conflicts(self, body):
        device = identifier(body.get("device"))
        with self.db() as db:
            if self.receiver(db) != device:
                return {"items": []}
            rows = db.execute("SELECT * FROM agenda WHERE owner=? AND receipt='conflict' ORDER BY rowid DESC LIMIT 50", (device,))
            return {"items": [self.item(row, True) for row in rows]}

    def accept_overlap(self, key, body):
        device = identifier(body.get("device"))
        with self.db() as db:
            row = self.find(db, key)
            if self.receiver(db) != device or row["owner"] != device:
                raise ApiError(403, "FORBIDDEN", "Overlappet hører til en anden modtager.")
            if row["receipt"] == "conflict":
                db.execute("UPDATE agenda SET state='pending', receipt='approvedOverlap' WHERE id=?", (row["id"],))
            return {"enabled": True}

    def finish(self, key, body):
        device, receipt = identifier(body.get("device")), body.get("receipt")
        if not isinstance(receipt, str) or receipt not in RECEIPTS:
            raise invalid("Kvitteringen kunne ikke læses.")
        with self.db() as db:
            row = self.find(db, key)
            if row["owner"] != device:
                raise ApiError(409, "CONFLICT", "Leveringen kan ikke kvitteres fra denne iPhone.")
            if receipt == "conflict" and row["receipt"] in ("approvedOverlap", "applyingOverlap"):
                return {"received": True}
            if row["state"] == "saved" and receipt == "interrupted":
                return {"received": True}
            recovered = row["receipt"] == "interrupted" and receipt in ("matched", "writeOnly")
            if row["state"] != "pending" and row["receipt"] not in (receipt, "changedDevice") and not recovered:
                raise ApiError(409, "CONFLICT", "Leveringen har allerede en kvittering.")
            db.execute("UPDATE agenda SET state=?,receipt=? WHERE id=?", (RECEIPTS[receipt][0], receipt, row["id"]))
            return {"received": True}


def register_phone_agenda(app, settings, authorize):
    service = PhoneAgenda(settings.output_root)

    def paired(request: Request, response: Response):
        authorize(request, settings)
        response.headers["Cache-Control"] = "no-store"

    def desktop(request: Request):
        if not request.client or request.client.host not in ("127.0.0.1", "::1"):
            raise ApiError(403, "FORBIDDEN", "Agendaen kan kun redigeres fra FadedAI på denne PC.")

    async def data(request: Request):
        raw = bytearray()
        async for part in request.stream():
            if len(raw) + len(part) > 4096:
                raise invalid("Forslaget er for stort.")
            raw.extend(part)
        try:
            result = json.loads(raw)
            if not isinstance(result, dict):
                raise ValueError()
            return result
        except (ValueError, RecursionError):
            raise invalid("Forslaget kunne ikke læses.") from None

    router = APIRouter(prefix="/api/modules/v1/phone-agenda", dependencies=[Depends(paired)], include_in_schema=False)

    @router.post("", dependencies=[Depends(desktop)])
    def enqueue(body: dict = Depends(data)):
        return service.enqueue(body)

    @router.get("", dependencies=[Depends(desktop)])
    def recent():
        return service.get()

    @router.get("/{key}", dependencies=[Depends(desktop)])
    def status(key: str):
        return service.get(key)

    @router.put("/receiver")
    def bind(body: dict = Depends(data)):
        return service.bind(body)

    @router.put("/next")
    def next_item(body: dict = Depends(data)):
        return service.next(body)

    @router.put("/conflicts")
    def conflicts(body: dict = Depends(data)):
        return service.conflicts(body)

    @router.put("/{key}/accept-overlap")
    def accept_overlap(key: str, body: dict = Depends(data)):
        return service.accept_overlap(key, body)

    @router.put("/{key}/begin")
    def begin(key: str, body: dict = Depends(data)):
        return service.begin(key, body)

    @router.put("/{key}/finish")
    def finish(key: str, body: dict = Depends(data)):
        return service.finish(key, body)

    app.include_router(router)
    return service
