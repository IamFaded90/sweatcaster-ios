"""Prepare spoken errands locally and hand confirmed appointments to the paired phone."""

from datetime import datetime, timedelta
import json
import re
from uuid import UUID, uuid4

from sweatcaster.desktop_models import ModelError
from sweatcaster.desktop_runtime import DesktopError


QUEUE = "/api/modules/v1/phone-agenda"
MAIL = "/api/modules/v1/mail-appointments"
REMINDER = re.compile(r"\b(?:(?:på)?mind[e]? mig (?:lige )?(?:om|på)|(?:lav|opret|tilføj|send|sæt).*?(?:påmindelse|reminder)|husk mig på)\b", re.I)
EVENT = re.compile(r"\b(?:tilføje?|oprette?|læg(?:ge)?|indsæt(?:te)?|booke?|sæt(?:te)?|skrive?|lave?|opret)\b.{0,140}\b(?:kalender(?:en)?|aftale|begivenhed|møde)\b", re.I)
MAIL_LOOKUP = re.compile(r"(?=.*\b(?:gmail|mail(?:s|en)?)\b)(?=.*\b(?:aftale\w*|værksted\w*|møde\w*)\b)(?=.*\b(?:søg|find|tjek|hent|se|vis|hvornår)\b)", re.I)
TIME = re.compile(r"(?<!\w)(?:kl(?:okken)?\.?\s*(\d{1,2})(?:[:.](\d{2}))?|(\d{1,2}):(\d{2}))(?!\d)", re.I)
DAY = re.compile(r"\b(i overmorgen|i morgen|imorgen|i dag|idag|\d{4}-\d\d-\d\d)\b", re.I)
SAVE = re.compile(r"(?:ja(?: tak)?(?:,? (?:gem|send) (?:den|det))?|(?:gem|send|tilføj|læg)(?: den| det)?(?: (?:til (?:min )?iphone|i (?:min )?kalender(?:en)?))?|det er (?:rigtigt|korrekt))[.! ]*", re.I)
CANCEL = re.compile(r"(?:nej(?: tak)?|glem det|annull[eé]r|drop det)[.! ]*", re.I)
WALL_TIME = re.compile(r"\d{4}-\d\d-\d\dT\d\d:\d\d")
FIELDS = ("title", "location", "start", "end")
DRAFT_SCHEMA = {"type": "object", "additionalProperties": False, "required": list(FIELDS),
                "properties": {field: {"type": "string"} for field in FIELDS}}


def new_draft(kind):
    return {"id": str(uuid4()), "kind": kind, "title": "", "start": "", "end": "", "location": ""}


def date_value(value):
    if not value:
        return None
    try:
        if not isinstance(value, str) or not WALL_TIME.fullmatch(value):
            raise ValueError
        naive = datetime.fromisoformat(value)
        local = naive.astimezone()
        if datetime.fromtimestamp(local.timestamp()) != naive or naive.replace(fold=1).astimezone() != local:
            raise ValueError
        return local
    except (OSError, OverflowError, ValueError):
        raise DesktopError("Vælg en entydig lokal dato og tid. Tjek også skiftet til eller fra sommertid.", 422) from None


def checked_draft(raw):
    try:
        if not isinstance(raw, dict) or raw.get("kind") not in ("event", "reminder"):
            raise ValueError
        key = str(UUID(raw["id"]))
        result = {"id": key, "kind": raw["kind"]}
        for field, limit in (("title", 120), ("location", 240), ("start", 16), ("end", 16)):
            value = raw.get(field, "")
            if not isinstance(value, str) or len(value) > limit or any(ord(char) < 32 for char in value):
                raise ValueError
            result[field] = value.strip()
        return result
    except (KeyError, ValueError, TypeError, AttributeError):
        raise DesktopError("Tjek aftalens titel, dato og sted, og prøv igen.", 422) from None


class DesktopAgenda:
    def __init__(self, backend, models, *, now=datetime.now):
        self.backend, self.models, self.now = backend, models, now

    def list(self):
        return self.backend.request(QUEUE, timeout=6)

    def reply_draft(self, draft):
        event = draft["kind"] == "event"
        title = draft["title"] or ("Kalenderaftale" if event else "Påmindelse")
        when = draft["start"].replace("T", " kl. ") or "uden tidspunkt"
        if not draft["title"]:
            suffix = "Hvad skal den hedde?"
        elif event and not draft["start"]:
            suffix = "Hvilken dato og hvilket klokkeslæt skal aftalen starte?"
        else:
            end = (" til " + draft["end"].replace("T", " kl. ")) if event and draft["end"] else ""
            suffix = f"{when}{end}. Sig «gem den», eller fortæl hvad du vil ændre."
        return {"reply": f"{title}. {suffix}", "agendaDraft": draft}

    def submit(self, raw):
        draft = checked_draft(raw)
        start, end = date_value(draft["start"]), date_value(draft["end"])
        if not draft["title"] or (draft["kind"] == "event" and (not start or not end or end <= start)):
            return dict(self.reply_draft(draft), reply="Udfyld titlen. En kalenderaftale skal også have en start og en slutning efter start.")
        payload = dict(draft, start=start.isoformat() if start else None,
                       end=end.isoformat() if end and draft["kind"] == "event" else None)
        if draft["kind"] == "reminder":
            payload["location"] = ""
        row = self.backend.request(QUEUE, method="POST", body=payload, timeout=10)
        return {"reply": row.get("detail") or "Se leveringsstatus for din iPhone.", "agendaReceipt": row}

    def prepare(self, message, draft, *, editing=False):
        # Common, unambiguous forms should work even with Ollama occupied.
        now = self.now()
        day, clock = DAY.search(message), TIME.search(message)
        simple = REMINDER.search(message) if not editing and draft["kind"] == "reminder" else None
        if simple and day and clock and re.match(r"\s+(?:at\s+)?\S", message[simple.end():]):
            raw_day = day[0].lower()
            delta = {"i overmorgen": 2, "i morgen": 1, "imorgen": 1, "i dag": 0, "idag": 0}.get(raw_day)
            try:
                date = (now + timedelta(days=delta)).date() if delta is not None else datetime.fromisoformat(raw_day).date()
                moment = datetime.combine(date, datetime.min.time()).replace(
                    hour=int(clock[1] or clock[3]), minute=int(clock[2] or clock[4] or 0))
                title = TIME.sub("", DAY.sub("", message[simple.end():])).strip(" ,.!?")
                title = re.sub(r"^at\s+", "", title, flags=re.I)
                if title and not re.search(r"\b(?:til|ændr|eller|gentag|hver)\b", message[clock.end():], re.I):
                    return self.reply_draft(dict(draft, title=title[:120], start=moment.isoformat(timespec="minutes")))
            except ValueError:
                pass
        prompt = (
            "Udfyld et uforpligtende kalenderudkast ud fra den danske besked. Lokal dato og tid er "
            + now.isoformat(timespec="minutes") + ". Brug ISO lokal tid YYYY-MM-DDTHH:MM. "
            "Svar kun med et JSON-objekt med title, start, end, location (strenge). "
            "Bevar felter fra udkastet ved en rettelse. Ved uklar dato eller uden klokkeslæt, lad start og end være tomme. "
            "Opfind ingen titel, sted eller aftale, og udfør ingen handling. Udkast: " + json.dumps(draft, ensure_ascii=False))
        try:
            result = self.models.chat([{"role": "system", "content": prompt}, {"role": "user", "content": message}],
                                      model="auto", private=True, schema=DRAFT_SCHEMA)
            fields = json.loads(result["text"])
            draft = checked_draft({**draft, **{key: fields[key] for key in FIELDS
                                               if isinstance(fields.get(key), str)}})
            start = date_value(draft["start"])
            if draft["kind"] == "event" and start and not draft["end"]:
                draft["end"] = (start + timedelta(hours=1)).strftime("%Y-%m-%dT%H:%M")
            date_value(draft["end"])
            if draft["kind"] == "reminder":
                draft.update(end="", location="")
        except (ModelError, DesktopError, ValueError, OSError, KeyError, TypeError, AttributeError):
            return dict(self.reply_draft(draft), reply="Jeg kunne ikke læse tidspunktet sikkert. Du kan udfylde udkastet her eller gentage dato, klokkeslæt og titel.")
        return self.reply_draft(draft)

    def from_mail(self, message):
        data = self.backend.request(MAIL, timeout=10)
        if not data.get("enabled"):
            return {"reply": "Åbn Gmail-aftaler hos en agent på iPhone og slå aftalesøgning til. Så kan jeg finde aftalerne her på PC’en."}
        words = re.findall(r"[a-zæøå]{4,}", message.casefold())
        items = []
        for row in data.get("appointments", []):
            if not isinstance(row, dict) or row.get("revisionStatus") not in ("active", None):
                continue
            title = str(row.get("title", ""))
            if not title:
                continue
            draft = new_draft("event")
            draft.update(title=title[:120], location=str(row.get("location") or "")[:240])
            for key in ("start", "end"):
                if isinstance(row.get(key), (int, float)):
                    draft[key] = datetime.fromtimestamp(row[key]).strftime("%Y-%m-%dT%H:%M")
            if draft["start"] and not draft["end"]:
                draft["end"] = (datetime.fromisoformat(draft["start"]) + timedelta(hours=1)).strftime("%Y-%m-%dT%H:%M")
            score = sum(word[:5] in (title + " " + draft["location"]).casefold() for word in words)
            items.append((score, draft))
        if not items:
            return {"reply": data.get("notice") or "Agentens seneste gennemgang af Gmail indeholder ingen kommende aftaler."}
        items.sort(key=lambda item: -item[0])
        options = [draft for _, draft in items[:6]]
        if len(options) == 1 or (items[0][0] > items[1][0]):
            return self.reply_draft(options[0])
        return {"reply": "Her er de kommende aftaler fra din Gmail. Vælg den, du vil sende til iPhone.", "agendaChoices": options}

    def route(self, body):
        action, msg = body.get("action"), body.get("message")
        if action == "agenda-submit":
            return self.submit(body.get("agenda"))
        if action == "agenda-draft":
            return self.reply_draft(checked_draft(body["agenda"]) if body.get("agenda") else new_draft("event"))
        if action or body.get("confirmation") or body.get("references") or not isinstance(msg, str):
            return None
        msg = msg.strip()[:1600]
        if not msg:
            return None
        if (re.search(r"\b(?:status|gemt|modtaget|kommet (?:ind|frem)|nået frem)\b", msg, re.I)
                and re.search(r"\b(?:iphone|telefonen|påmindelsen|kalenderaftalen)\b", msg, re.I)):
            listing = self.list()
            items = listing.get("items") or []
            return {"reply": ("\n".join(f"{row['title']}. {row['detail']}" for row in items[:4])
                              if items else "Der er ingen kalenderaftaler eller påmindelser sendt fra denne PC endnu.")}
        if body.get("agenda") and SAVE.fullmatch(msg):
            return self.submit(body["agenda"])
        if body.get("agenda") and CANCEL.fullmatch(msg):
            return {"reply": "Udkastet er lagt væk.", "agendaDismissed": True}
        if re.search(r"\b(?:lad være|ikke (?:tilføj|gem|send|opret)|undlad)\b", msg, re.I):
            return None
        if body.get("agenda") and re.search(r"\b(?:svarforslag|udkast til (?:et )?svar|(?:foreslå|skriv|lav) (?:et )?svar)\b", msg, re.I):
            draft = checked_draft(body["agenda"])
            fact = f"{draft['title']} {draft['start'].replace('T', ' kl. ')} {draft['location']}".strip()
            result = self.models.chat([{"role": "system", "content":
                "Skriv kun et kort dansk mailudkast til brugerens gennemgang. En aftale er foreslået. "
                "Aftalens tilgængelighed er ukendt. Opfind ingen afsender, ledige tider eller afsendelse."},
                {"role": "user", "content": json.dumps({"aftale": fact, "ønske": msg}, ensure_ascii=False)}],
                model="auto", private=True)
            return {"reply": "Udkast til svar:\n\n" + result["text"], "retainAgenda": True}
        if MAIL_LOOKUP.search(msg):
            return self.from_mail(msg)
        kind = "reminder" if REMINDER.search(msg) else "event" if EVENT.search(msg) else None
        if kind:
            return self.prepare(msg, new_draft(kind))
        if body.get("agenda") and (DAY.search(msg) or TIME.search(msg) or re.match(
                r"(?:ret|flyt|ændr|kald|titlen|stedet|fra|på \w+dag|den \d|det er (?:kl|den)|den skal)", msg, re.I)):
            return self.prepare(msg, checked_draft(body["agenda"]), editing=True)
        if body.get("agenda") and not checked_draft(body["agenda"])["title"] and len(msg) <= 120 and not msg.endswith("?"):
            return self.reply_draft(dict(checked_draft(body["agenda"]), title=msg))
        return None
