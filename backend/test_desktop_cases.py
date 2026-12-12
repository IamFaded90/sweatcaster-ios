import json
from concurrent.futures import ThreadPoolExecutor
from email.message import EmailMessage
from types import SimpleNamespace
from uuid import uuid4

import pytest

from sweatcaster.arian_case_store import CaseError, CaseStore
from sweatcaster.desktop_cases import DesktopCases, classify
from sweatcaster.desktop_runtime import DesktopError


def test_resume_case_and_iphone_note_without_context_leak(tmp_path):
    desk = DesktopCases(tmp_path, None)
    a = desk.route({"message": "Opret en sag om Garantisag"})["caseId"]
    assert desk.route({"message": "Åbn sagen om Garantisag"})["caseId"] == a
    desk.route({"caseId": a, "message": "Tilføj en beslutning: Jeg beholder skærmen."})
    assert desk.route({"message": "Hvad er status?"}) is None
    assert "beholder skærmen" in DesktopCases(tmp_path, None).route({"caseId": a, "message": "Hvor kom vi til?"})["reply"]
    assert not desk.store.listing(paired=True)["cases"]
    with pytest.raises(CaseError):
        desk.store.note(a, "draft", "ukendt", paired=True)
    desk.action({"action": "share", "caseId": a, "enabled": True})
    uid = uuid4().hex
    with ThreadPoolExecutor(max_workers=2) as pool:
        list(pool.map(lambda i: desk.store.note(a, "task", "Ring på tirsdag", uid, paired=True), range(2)))
    assert [(e["kind"], e["device"]) for e in desk.get(a)["entries"]] == [("decision", "PC"), ("task", "iPhone")]
    desk.action({"action": "share", "caseId": a, "enabled": False})
    with pytest.raises(CaseError):
        desk.store.detail(a, paired=True)


class EvidenceModel:
    def chat(self, messages, *, model, private, schema):
        assert private and model == "auto"
        return {"text": json.dumps({"rows": [
            {"index": 0, "passage": 1, "quote": "Garanti i 3 år", "status": "supports"},
            {"index": 1, "passage": 3, "quote": "GRATIS INSTALLATION – OPDIGTET", "status": "supports"}]})}


def test_three_offers_and_missing_evidence_are_reproducible(tmp_path):
    desk = DesktopCases(tmp_path, EvidenceModel())
    case = desk.store.create("Tilbud")["id"]
    desk.action({"caseId": case, "action": "criteria", "criteria": ["Garanti i 3 år", "Montering inkluderet"]})
    for name in ("Blå", "Gul", "Rød"):
        desk.ingest(case, name + ".txt", ("Garanti i 3 år\nLeverandør " + name).encode(), "offer")
    report = desk.action({"caseId": case, "action": "compare"})["report"]
    assert len(report["offers"]) == 3 and not report["outdated"]
    for offer in report["offers"]:
        assert [r["status"] for r in offer["rows"]] == ["supports", "unconfirmed"]
        assert offer["rows"][0]["quote"] == "Garanti i 3 år"
        assert not offer["rows"][1]["quote"]
    added = desk.ingest(case, "Nyt.txt", b"Garanti 1 uge", "offer")
    assert added["report"]["outdated"]
    assert desk.action({"caseId": case, "action": "compare"})["report"]["offers"][-1]["rows"][0]["status"] == "review"
    revision = added["generation"] - 1
    with pytest.raises(CaseError):
        desk.store.save_report(case, {"generation": revision, "offers": []})
    template = desk.action({"caseId": case, "action": "template", "title": "Næste indkøb"})
    assert template["criteria"] == added["criteria"] and not template["sources"]
    assert "OPDIGTET" not in json.dumps(desk.get(case)["report"])


def test_same_document_retry_and_read_scope(tmp_path):
    desk = DesktopCases(tmp_path, None)
    case = desk.store.create("A")["id"]
    other = desk.store.create("B")["id"]
    mail = EmailMessage()
    mail["Subject"] = "aftale"
    mail["From"] = "test@example.com"
    mail.set_content("Prisen er aftalt til DKK 1200.")
    data = mail.as_bytes()
    item = desk.ingest(case, "aftale.eml", data, "source")["sources"][0]["id"]
    assert len(desk.ingest(case, "aftale.eml", data, "source")["sources"]) == 1
    assert desk.source(case, item) == ("aftale.eml", "message/rfc822", data)
    assert "DKK 1200" in " ".join(desk.action({"caseId": case, "action": "read", "sourceId": item})["passages"])
    with pytest.raises(DesktopError):
        desk.source(other, item)
    for name in ("../a.txt", "a.txt:stream", "a.html", "bad\x00.txt"):
        with pytest.raises(DesktopError):
            desk.ingest(case, name, b"text", "offer")
    desk.action({"caseId": case, "action": "removeSource", "confirmed": True, "sourceId": item})
    with pytest.raises(DesktopError):
        desk.source(case, item)


def test_original_quoted_text_and_no_faked_draft_without_a_model(tmp_path):
    desk = DesktopCases(tmp_path, None)
    key = desk.store.create("Værksted")["id"]
    desk.ingest(key, "pris.txt", b"Prisen er 1245 kr.", "source")
    reply = desk.route({"caseId": key, "message": "Hvad er prisen i bilaget?"})
    assert "pris.txt, afsnit 1" in reply["reply"] and "1245" in reply["reply"]
    desk.route({"caseId": key, "message": "Lav et svarudkast om prisen"})
    assert not desk.get(key)["entries"]
    assert desk.route({"caseId": key, "message": "Vis processerne på denne PC"}) is None


def test_office_and_gmail_use_existing_read_only_routes(tmp_path):
    class Backend:
        output = tmp_path
        def request(self, path, **kw):
            if path.endswith("xlsx"):
                assert kw["raw"] == b"example" and kw["method"] == "POST"
                return {"text": "Dør 1200 kr"}
            assert "/composio/gmail/" in path and "method" not in kw
            if "/messages?" in path:
                assert "%26" in path
                return {"messages": [{"id": "123abc", "subject": "Original"}]}
            assert path.endswith("/123abc")
            return {"messageID": "123abc", "text": "Din bekræftede pris er 1200 kr"}
    desk = DesktopCases(tmp_path, None, Backend())
    key = desk.store.create("Leverance")["id"]
    desk.ingest(key, "tilbud.xlsx", b"example", "offer")
    assert desk.action({"caseId": key, "action": "mailSearch", "query": "A&B"})["messages"][0]["subject"] == "Original"
    assert len(desk.action({"caseId": key, "action": "attachMail", "messageID": "123abc"})["sources"]) == 2


def test_phone_api_authorizes_and_rechecks_sharing(tmp_path):
    from fastapi import FastAPI, HTTPException
    from fastapi.responses import JSONResponse
    from fastapi.testclient import TestClient
    from sweatcaster.arian_case_routes import register_arian_cases
    from sweatcaster.dto import ApiError

    app = FastAPI()
    @app.exception_handler(ApiError)
    async def report(request, exc):
        return JSONResponse({"error": exc.code}, status_code=exc.status_code)
    def authorize(request, settings):
        if request.headers.get("authorization") != "Bearer test":
            raise HTTPException(401)
    register_arian_cases(app, SimpleNamespace(output_root=tmp_path), authorize)
    store = CaseStore(tmp_path)
    key = store.create("Privat indkøb")["id"]
    client = TestClient(app)
    path = "/api/modules/v1/arian-cases"
    auth = {"Authorization": "Bearer test"}
    assert client.get(path).status_code == 401
    assert client.get(path + "/" + key, headers=auth).status_code == 404
    assert not client.get(path, headers=auth).json()["cases"]
    store.settings(key, share=True)
    assert client.get(path, headers=auth).json()["cases"][0]["id"] == key
    body = {"kind": "draft", "text": "Mit udkast", "requestId": uuid4().hex}
    saved = client.put(path + "/" + key + "/notes", json=body, headers=auth)
    assert saved.status_code == 200 and saved.headers["cache-control"] == "no-store"
    assert saved.json()["entries"][0]["device"] == "iPhone"
    store.settings(key, share=False)
    assert client.put(path + "/" + key + "/notes", json=body, headers=auth).status_code == 404


def test_followup_only_new_priced_offers_are_compared(tmp_path):
    from sweatcaster.desktop_followups import FollowUps
    mail = {}

    class Backend:
        output = tmp_path

        def request(self, path, **kw):
            assert "method" not in kw
            if "/messages?" in path:
                return {"messages": [{"id": key} for key in mail]}
            key = path.rsplit("/", 1)[-1]
            return {"messageID": key, "text": mail[key]}

    cases = DesktopCases(tmp_path, None, Backend())
    key = cases.store.create("Testtilbud")["id"]
    cases.store.settings(key, criteria=["Levering"])
    compared = []
    cases.compare = lambda owner: compared.append(owner)
    clock = [1000]
    follow = FollowUps(tmp_path, cases, clock=lambda: clock[0])
    follow.action({"action":"create", "query":"from:example@example.org", "caseId":key})
    follow.tick()
    mail.update(reply="Tak!\n> Tilbud på 1.240 kr.", invoice="Faktura til tilbud 560 kr.",
                other="Vores fragt koster 50 kr.", old="Tak!\nFra: Privat\nTilbud til 400 kr.")
    clock[0] += 301
    follow.tick()
    assert not compared and [s["role"] for s in cases.get(key)["sources"]] == ["source"] * 4
    mail.update(new="Her er vores tilbud. I alt 2700 kr.")
    for _ in range(2):
        clock[0] += 301
        follow.tick()
    assert compared == [key]
    assert sorted(s["role"] for s in cases.get(key)["sources"]) == ["offer"] + ["source"] * 4
