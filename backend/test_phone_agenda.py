from concurrent.futures import ThreadPoolExecutor
from types import SimpleNamespace
from uuid import uuid4

import pytest
from fastapi import FastAPI, HTTPException
from fastapi.responses import JSONResponse
from fastapi.testclient import TestClient

from sweatcaster.dto import ApiError
from sweatcaster.phone_agenda import PhoneAgenda, register_phone_agenda


def reminder():
    return {"id": str(uuid4()), "kind": "reminder", "title": "Hent billetten"}


def event():
    return dict(reminder(), kind="event", start="2099-12-03T11:00:00+01:00", end="2099-12-03T12:00:00+01:00")


def test_offline_delivery_and_retry_across_restart(tmp_path):
    queue, item = PhoneAgenda(tmp_path), event()
    phone = {"device": str(uuid4())}
    assert queue.get() == {"items": [], "receiverReady": False}
    row = queue.enqueue(item)
    assert row["state"] == "pending" and row["start"].endswith("T10:00:00Z")
    assert queue.enqueue(dict(item, start=row["start"])) == row
    with pytest.raises(ApiError):
        queue.enqueue(dict(item, title="En anden aftale"))
    assert not queue.next(phone)["enabled"]
    queue.bind(dict(phone, action="enable"))
    assert PhoneAgenda(tmp_path).next(phone)["item"]["id"] == item["id"]
    with ThreadPoolExecutor(2) as pool:
        claims = list(pool.map(lambda _: queue.begin(item["id"], phone)["first"], range(2)))
    assert sorted(claims) == [False, True]
    with pytest.raises(ApiError):
        queue.finish(item["id"], {"device": str(uuid4()), "receipt": "matched"})
    assert queue.finish(item["id"], dict(phone, receipt="interrupted"))["received"]
    assert queue.finish(item["id"], dict(phone, receipt="writeOnly"))["received"]
    assert queue.finish(item["id"], dict(phone, receipt="writeOnly"))["received"]
    assert queue.finish(item["id"], dict(phone, receipt="interrupted"))["received"]
    assert queue.get(item["id"])["state"] == "saved" and queue.next(phone)["item"] is None


def test_explicit_reassignment_never_replays_ambiguous_write(tmp_path):
    queue, original, new = PhoneAgenda(tmp_path), {"device": str(uuid4())}, {"device": str(uuid4())}
    old, waiting = reminder(), reminder()
    queue.bind(dict(original, action="enable"))
    queue.enqueue(old)
    queue.enqueue(waiting)
    queue.begin(old["id"], original)
    with pytest.raises(ApiError):
        queue.bind(dict(new, action="enable"))
    queue.bind(dict(new, action="replace"))
    assert queue.get(old["id"])["state"] == "needsReview"
    assert not queue.next(original)["enabled"]
    assert queue.next(new)["item"]["id"] == waiting["id"]
    queue.finish(old["id"], dict(original, receipt="matched"))
    assert queue.get(old["id"])["state"] == "saved"


def test_calendar_conflict_requires_phone_approval(tmp_path):
    queue, phone, item = PhoneAgenda(tmp_path), {"device": str(uuid4())}, event()
    queue.bind(dict(phone, action="enable"))
    queue.enqueue(item)
    queue.begin(item["id"], phone)
    queue.finish(item["id"], dict(phone, receipt="conflict"))
    assert not queue.next(phone)["item"] and queue.get(item["id"])["state"] == "needsReview"
    assert queue.conflicts(phone)["items"][0]["id"] == item["id"]
    with pytest.raises(ApiError):
        queue.accept_overlap(item["id"], {"device": str(uuid4())})
    queue.accept_overlap(item["id"], phone)
    queue.finish(item["id"], dict(phone, receipt="conflict"))
    assert queue.next(phone)["item"]["allowOverlap"]
    assert queue.begin(item["id"], phone)["first"]
    assert not queue.begin(item["id"], phone)["first"]
    queue.finish(item["id"], dict(phone, receipt="matched"))
    assert not queue.conflicts(phone)["items"] and queue.get(item["id"])["state"] == "saved"


@pytest.mark.parametrize("changes", [
    {"start": "2099-12-03T11:00:00"}, {"start": "2000-01-01T10:00:00Z"},
    {"kind": "event", "start": "2099-12-03T11:00:00Z", "end": "2099-12-03T10:00:00Z"},
    {"kind": "script"}, {"location": "somewhere"}, {"title": ""}, {"unknown": "ignored?"},
])
def test_malformed_or_ambiguous_dates_cannot_be_queued(tmp_path, changes):
    with pytest.raises(ApiError):
        PhoneAgenda(tmp_path).enqueue(dict(reminder(), **changes))


def test_route_pairing_and_desktop_boundaries(tmp_path):
    app = FastAPI()

    @app.exception_handler(ApiError)
    async def report(request, error):
        return JSONResponse({"error": error.code}, status_code=error.status_code)

    def authorize(request, settings):
        if request.headers.get("authorization") != "Bearer pairing-test":
            raise HTTPException(401)

    register_phone_agenda(app, SimpleNamespace(output_root=tmp_path), authorize)
    paired = {"authorization": "Bearer pairing-test"}
    def at_address(address):
        async def caller(scope, receive, send):
            await app(dict(scope, client=(address, 1)), receive, send)
        return TestClient(caller)

    local = at_address("127.0.0.1")
    phone = at_address("192.168.3.2")
    path = "/api/modules/v1/phone-agenda"
    item = reminder()
    assert local.post(path, json=item).status_code == 401
    assert phone.post(path, headers=paired, json=item).status_code == 403
    assert phone.get(path, headers=paired).status_code == 403
    response = local.post(path, headers=paired, json=item)
    assert response.status_code == 200 and response.headers["Cache-Control"] == "no-store"
    device = {"device": str(uuid4())}
    assert phone.put(path + "/next", json=device).status_code == 401
    assert phone.put(path + "/receiver", headers=paired, json=dict(device, action="enable")).json()["enabled"]
    assert phone.put(path + "/next", headers=paired, json=device).json()["item"]["id"] == item["id"]
    assert local.post(path, headers=paired, content=b"x" * 5000).status_code == 422
