from datetime import datetime
import json

import pytest

from sweatcaster.desktop_agenda import DesktopAgenda, MAIL, QUEUE, checked_draft, new_draft
from sweatcaster.desktop_runtime import DesktopError


class PC:
    def __init__(self):
        self.sent = {}
        self.mail = {"enabled": False}

    def request(self, path, *, method="GET", body=None, timeout):
        if path == MAIL:
            return self.mail
        assert path == QUEUE
        if method == "POST":
            self.sent.setdefault(body["id"], dict(body, state="pending", detail="Venter på iPhone"))
            return self.sent[body["id"]]
        return {"items": list(self.sent.values()), "receiverReady": True}


class Local:
    def chat(self, messages, *, model, private, schema):
        assert model == "auto" and private and schema["type"] == "object"
        return {"text": json.dumps({"title": "Cykelværksted", "start": "2026-12-05T14:00", "end": "", "location": "Valby"})}


def test_spoken_reminder_is_editable_before_delivery_and_retries_reuse_id():
    pc = PC()
    agenda = DesktopAgenda(pc, None, now=lambda: datetime(2026, 12, 3, 10))
    draft = agenda.route({"message": "Mind mig om at ringe til Bo i morgen klokken 14"})["agendaDraft"]
    assert (draft["title"], draft["start"], pc.sent) == ("ringe til Bo", "2026-12-04T14:00", {})
    assert agenda.route({"agenda": draft, "message": "Nej tak"})["agendaDismissed"]
    assert not pc.sent
    for msg in ("Gem den", "Ja tak"):
        row = agenda.route({"message": msg, "agenda": draft})["agendaReceipt"]
        assert row["state"] == "pending" and row["end"] is None
        assert datetime.fromisoformat(row["start"]).tzinfo
    assert len(agenda.list()["items"]) == 1


def test_calendar_model_output_never_schedules_without_preview():
    pc = PC()
    agenda = DesktopAgenda(pc, Local())
    draft = agenda.route({"message": "Sæt cykelværksted i min kalender lørdag kl. 14"})["agendaDraft"]
    assert draft["end"] == "2026-12-05T15:00" and not pc.sent
    draft["end"] = draft["start"]
    result = agenda.route({"action": "agenda-submit", "agenda": draft})
    assert result["agendaDraft"] == draft and not pc.sent
    with pytest.raises(DesktopError):
        checked_draft(dict(draft, id="bad"))


def test_mail_to_calendar_only_lists_enabled_active_appointments():
    pc = PC()
    agenda = DesktopAgenda(pc, None)
    message = {"message": "Find min aftale med værkstedet i Gmail"}
    assert "slå aftalesøgning til" in agenda.route(message)["reply"]
    pc.mail = {"enabled": True, "appointments": [
        {"title": "Værksted", "start": datetime(2026, 12, 9, 15).timestamp()},
        {"title": "Padel", "start": datetime(2026, 12, 9, 17).timestamp()},
        {"title": "Tidligere værksted", "revisionStatus": "cancelled"},
    ]}
    result = agenda.route(message)
    assert result["agendaDraft"]["title"] == "Værksted" and not pc.sent
    assert agenda.route({"message": "Hvordan virker et kompas?"}) is None
    draft = dict(new_draft("reminder"), title="Køb mælk")
    assert agenda.submit(draft)["agendaReceipt"]["start"] is None
