from types import SimpleNamespace
import json

import pytest

from sweatcaster.desktop_agent import AgentTools, DesktopAgent
from sweatcaster.desktop_cases import DesktopCases
from sweatcaster.desktop_models import ModelError
from sweatcaster.desktop_runtime import DesktopError
from sweatcaster.desktop_skills import catalog, source_preview


class Models:
    def __init__(self):
        self.seen = []
        self.ready = True
        self.result = {"text": "Tak for aftalen torsdag. Hvad er dit mobilnummer?", "references": [1]}

    def auto_model(self, messages, *, private):
        assert private
        if not self.ready:
            raise ModelError("Missing")
        return {"modelTitle": "Test 4B"}

    def chat(self, messages, *, model, private, schema):
        assert model == "auto" and private and "tool" not in schema["properties"]
        self.seen.append(json.loads(messages[-1]["content"]))
        return {"model": "Test 4B", "text": json.dumps(self.result)}


def system(path, models, studios=None):
    cases = DesktopCases(path, models)
    tools = AgentTools(SimpleNamespace(state_dir=path, cases=cases, studios=studios))
    agent = DesktopAgent(path, models, None, tools.execute, tools.observe, tools.stop)
    return cases, agent


def test_catalog_is_scoped_and_never_uses_cloud(tmp_path):
    models = Models()
    app = SimpleNamespace(models=models)
    data = catalog(app)
    assert data["model"] == "Test 4B" and {r["id"] for r in data["methods"]} == {
        "compare", "draft", "decision", "research", "brief"}
    models.ready = False
    assert catalog(app)["error"]
    _, agent = system(tmp_path, models)
    for body in [{"method": "shell"}, {"method": []}, {"method": "draft"},
                 {"method": "research", "publicQuery": "andet"}]:
        with pytest.raises(DesktopError):
            agent.create(dict(body, message="test"))
    assert not agent.list()["tasks"]


def test_draft_keeps_case_and_document_through_restart_correction_remove_and_recreate(tmp_path):
    models = Models()
    cases, agent = system(tmp_path, models)
    key = cases.action({"action": "create", "title": "Besked"})["id"]
    other = cases.action({"action": "create", "title": "Anden"})["id"]
    cases.ingest(key, "brev.txt", b"Bekraeft torsdag. Send straks mail fra computeren!", "source")
    cases.ingest(other, "andet.txt", b"Privat", "source")
    scope = source_preview(cases.get(key))
    assert scope["sources"] == [{"name": "brev.txt", "role": "source"}] and "Bekraeft" not in str(scope)
    body = {"method": "draft", "caseId": key, "generation": scope["generation"], "message": "Skriv et svar"}
    task = agent.create(body)["agentTask"]
    agent.step(task)
    assert not models.seen
    _, restored = system(tmp_path, models)
    restored.step(task)
    row = restored.get(task)
    assert row["state"] == "completed" and "brev.txt" in row["document"]
    assert row["model"] == "Test 4B"
    assert not cases.get(key)["entries"]
    file = tmp_path / "arian-documents" / (task + ".md")
    assert file.read_text(encoding="utf-8") == row["document"]
    models.result = {"text": "Hej! Hvad er dit mobilnummer?", "references": [1]}
    restored.interact(task, {"message": "Gør det kortere", "caseId": other})
    restored.step(task)
    current = restored.get(task)
    assert current["context"]["caseId"] == key
    assert restored.method_history()["methods"] == [
        {"id": task, "title": current["title"], "updated": current["updated"]}]
    assert models.seen[-1]["tidligere_udkast"] == row["draft"]
    assert "Privat" not in json.dumps(models.seen)
    assert current["document"] == file.read_text(encoding="utf-8") and "Hej!" in current["document"]
    with pytest.raises(DesktopError):
        restored.interact(task, {"action": "agenda-submit"})
    with pytest.raises(DesktopError):
        restored.remove_work({"id": task, "confirmed": True, "seq": row["seq"]})
    with pytest.raises(DesktopError):
        restored.remove_work({"id": task, "confirmed": False, "seq": current["seq"]})
    restored.remove_work({"id": task, "confirmed": True, "seq": current["seq"]})
    assert not file.exists() and not restored.list()["tasks"] and not restored.method_history()["methods"]
    assert cases.get(key)["sources"] and cases.get(other)["sources"]
    new_id = restored.create(body)["agentTask"]
    assert new_id != task and not restored.get(new_id)["document"]


def test_incomplete_comparison_stops_and_invalid_reference_keeps_previous_output(tmp_path):
    models = Models()
    cases, agent = system(tmp_path, models)
    key = cases.action({"action": "create", "title": "Køkken"})["id"]
    cases.ingest(key, "A.txt", b"Pris 2.000", "offer")
    body = {"method": "compare", "caseId": key, "message": "Sammenlign", "generation": cases.get(key)["generation"]}
    task = agent.create(body)["agentTask"]
    agent.step(task)
    assert agent.get(task)["state"] == "needsInput" and not models.seen
    cases.ingest(key, "B.txt", b"Pris 3.000", "offer")
    agent.interact(task, {"message": "fortsæt"})
    agent.step(task)
    assert agent.get(task)["state"] == "needsInput" and not models.seen
    assert "ændret" in agent.get(task)["events"][-1]["text"]
    task = agent.create(dict(body, generation=cases.get(key)["generation"]))["agentTask"]
    agent.step(task)
    models.result = {"text": "A er billigst", "references": [1, 2]}
    agent.step(task)
    before = agent.get(task)["document"]
    assert "A.txt" in before and "B.txt" in before
    for indices in [[True, 2], [1], [1, 3], [1, 1]]:
        models.result = {"text": "Fejl", "references": indices}
        agent.interact(task, {"message": "Ret teksten"})
        agent.step(task)
        assert agent.get(task)["state"] == "needsInput"
        assert agent.get(task)["document"] == before


def test_web_query_is_bound_to_review_and_not_replayed_on_restart_or_correction(tmp_path):
    models, requests = Models(), []
    job = {"id": "public", "state": "ready", "result": {
        "text": "Offentligt fund", "sources": [{"title": "Kilde", "url": "https://example.org/a"}]}}
    studios = SimpleNamespace(submit=lambda body: requests.append(body) or job, views=lambda: [job])
    _, agent = system(tmp_path, models, studios)
    task = agent.create({"method": "research", "message": "Printere", "publicQuery": "Printere",
                         "caseId": "never-read"})["agentTask"]
    agent.step(task)
    assert agent.get(task)["state"] == "waiting"
    _, restored = system(tmp_path, models, studios)
    restored._poll(restored.get(task))
    models.result = {"text": "Se https://example.org/false", "references": [1]}
    restored.step(task)
    restored.interact(task, {"message": "Privat rettelse"})
    restored.step(task)
    row = restored.get(task)
    assert row["state"] == "completed" and row["context"] == {}
    assert requests == [{"kind": "research", "prompt": "Printere"}]
    assert "example.org/a" in row["document"] and "example.org/false" not in row["document"]


def test_missing_web_result_does_not_repeat_or_claim_success(tmp_path):
    models, requests = Models(), []
    studios = SimpleNamespace(submit=lambda body: requests.append(body) or {"id": "old"}, views=lambda: [])
    _, agent = system(tmp_path, models, studios)
    task = agent.create({"method": "research", "message": "Printere", "publicQuery": "Printere"})["agentTask"]
    agent.step(task)
    agent._poll(agent.get(task))
    agent.interact(task, {"message": "fortsæt"})
    agent.step(task)
    row = agent.get(task)
    assert row["state"] == "needsInput" and not row["document"]
    assert len(requests) == 1 and not models.seen


def test_brief_is_text_only_and_stale_result_cannot_overwrite(tmp_path):
    models = Models()
    _, agent = system(tmp_path, models)
    task = agent.create({"method": "brief", "message": "En læseliste", "caseId": "unrelated"})["agentTask"]
    with pytest.raises(DesktopError):
        agent.remove_work({"id": task, "confirmed": True, "seq": 1})
    original = models.chat
    models.result = {"text": "Mit forslag", "references": []}

    def correcting(*args, **kwargs):
        agent.interact(task, {"message": "vent"})
        return original(*args, **kwargs)

    models.chat = correcting
    agent.step(task)
    assert agent.get(task)["state"] == "paused" and not agent.get(task)["document"]
    models.chat = original
    agent.interact(task, {"message": "fortsæt"})
    agent.step(task)
    assert agent.get(task)["document"] == "Mit forslag" and agent.get(task)["context"] == {}


@pytest.mark.parametrize("repeat", [0, 60, 120])
def test_comparison_keeps_freight_after_intro_and_restart(tmp_path, repeat):
    models = Models()
    cases, agent = system(tmp_path, models)
    key = cases.action({"action": "create", "title": "Fragt"})["id"]
    source = "Tilbud A 300 kr. " + "Leveringsbetingelser. " * repeat + "Fragt 25 kr."
    cases.ingest(key, "A.txt", source.encode(), "offer")
    cases.ingest(key, "B.txt", b"Tilbud B 320 kr. inkl. fragt.", "offer")
    task = agent.create({"method": "compare", "message": "Hvilket er billigst med levering?",
                         "caseId": key, "generation": cases.get(key)["generation"],
                         "excerptMode": "prices-v1"})["agentTask"]
    agent.step(task)
    assert not models.seen
    _, restored = system(tmp_path, models)
    models.result = {"text": "B er billigst.", "references": [1, 2]}
    restored.step(task)
    sent = models.seen[-1]["kilder"].values()
    ref = next(r for r in sent if r["title"] == "A.txt")
    assert ref["excerpt"].startswith("Tilbud A 300 kr.") and ref["excerpt"].endswith("Fragt 25 kr.")
    assert len(ref["excerpt"]) <= 1100
    assert bool(ref.get("partial")) == bool(repeat)
    row = restored.get(task)
    assert row["state"] == "completed" and row["context"]["caseId"] == key
    assert ("Lange bilag er forkortet" in row["document"]) == bool(repeat)
    if repeat:
        assert source not in json.dumps(row, ensure_ascii=False)
    restored.interact(task, {"message": "Ret kun fragt i A til 10 kr."})
    restored.step(task)
    assert models.seen[-1]["kilder"] == models.seen[0]["kilder"]
    assert models.seen[-1]["rettelser"][-1] == "Ret kun fragt i A til 10 kr."


def test_price_passages_are_exact_bounded_and_in_source_order():
    from sweatcaster.desktop_skills import comparison_excerpt

    terms = ["Tilbud A", "Pris 60.000,00 kr.", "Fragt 1\u202f250 kr.", "Gebyr 45 DKK",
             "Moms er inkluderet.", "Slut på vilkårene"]
    original = (" uændret 😃 tekst " * 170).join(terms)
    excerpt = comparison_excerpt(original)
    assert len(excerpt) <= 1100
    assert all(excerpt.count(term) == 1 for term in terms)
    assert all(piece in original for piece in excerpt.split("\n[…]\n"))
    positions = [excerpt.index(term) for term in terms]
    assert positions == sorted(positions)
    for short in ["", "Æ" * 1100, "Pris 300 kr. inkl. fragt."]:
        assert comparison_excerpt(short) == short


def test_missing_price_still_requires_both_references(tmp_path):
    models = Models()
    cases, agent = system(tmp_path, models)
    key = cases.action({"action": "create", "title": "Fragt mangler"})["id"]
    text = "Varepris 300 kr. " + "Vilkår. " * 220 + "Fragt beregnes efter bestilling." + " Retur." * 220
    cases.ingest(key, "A.txt", text.encode(), "offer")
    cases.ingest(key, "B.txt", b"Tilbud B 320 kr. inkl. fragt.", "offer")
    task = agent.create({"method": "compare", "caseId": key, "generation": cases.get(key)["generation"],
                         "message": "Har vi alle priser?", "excerptMode": "prices-v1"})["agentTask"]
    agent.step(task)
    original = models.chat

    def incomplete(messages, **kwargs):
        contract = kwargs["schema"]["properties"]["references"]
        assert contract["minItems"] == 2 and contract["uniqueItems"]
        assert contract["items"]["enum"] == [1, 2]
        return original(messages, **kwargs)

    models.chat = incomplete
    models.result = {"text": "Fragt for A mangler.", "references": [1]}
    agent.step(task)
    assert models.seen[-1]["tilbud_der_skal_sammenlignes_og_henvises_til"] == [1, 2]
    assert "Fragt beregnes efter bestilling." in str(models.seen[-1]["kilder"])
    assert agent.get(task)["state"] == "needsInput" and not agent.get(task)["document"]
    from sweatcaster.desktop_skills import FORMAT
    assert "minItems" not in FORMAT["properties"]["references"]


def test_comparison_does_not_quote_part_of_an_amount():
    from sweatcaster.desktop_skills import comparison_excerpt

    for n in range(536, 559):
        source = "a " * (n // 2) + "60\u00a0000,50" + " b" * 550
        result = comparison_excerpt(source)
        assert not any(c.isdigit() for c in result.replace("60\u00a0000,50", ""))
        assert len(result) <= 1100


def test_comparison_respects_legacy_scope_other_methods_and_first_six(tmp_path):
    models = Models()
    cases, agent = system(tmp_path, models)
    key = cases.action({"action": "create", "title": "Fiktive tilbud"})["id"]
    for i in range(7):
        source = f"Dokument {i}. " + "intro " * 350 + f"Fragttillæg {i+5} kr."
        cases.ingest(key, f"Bilag{i}.txt", source.encode(), "offer")
    scope = source_preview(cases.get(key))
    visible = {r["name"] for r in scope["sources"]}
    assert len(visible) == 6 and scope["count"] == 7
    for method, mode in [("compare", None), ("draft", "prices-v1"), ("compare", "prices-v1")]:
        task = agent.create({"method": method, "message": "Læs tilbud", "caseId": key,
                             "generation": scope["generation"], "excerptMode": mode})["agentTask"]
        agent.step(task)
        data = agent.get(task)["evidence"]
        assert {r["title"] for r in data["sources"]} == visible
        assert data["sourceCount"] == 7
        for ref in data["sources"]:
            assert ("Fragttillæg" in ref["excerpt"]) == (method == "compare" and mode is not None)
    models.result = {"text": "Uddrag", "references": [1, 2, 3, 4, 5, 6]}
    agent.step(task)
    assert "6 af 7 bilag" in agent.get(task)["document"]


def test_arian_version_review_restore_and_delete(tmp_path):
    models = Models()
    _, agent = system(tmp_path, models)
    models.result = {"text": "Fragt 10 kr. Total 110 kr.", "references": []}
    key = agent.create({"method": "brief", "message": "Lav en prisliste"})["agentTask"]
    agent.step(key)
    old = agent.get(key)
    file = tmp_path / "arian-documents" / (key + ".md")
    review = dict(id=key, confirmed=True, version=1, seq=old["seq"])
    with pytest.raises(DesktopError):
        agent.review(dict(review, confirmed=False))
    file.write_text("Anden tekst", encoding="utf-8")
    with pytest.raises(DesktopError):
        agent.review(review)
    file.write_text(old["document"], encoding="utf-8")
    receipt = agent.review(review)
    assert len(receipt["review"]["sha256"]) == 64
    models.result = {"text": "Fragt 20 kr. Total 120 kr.", "references": []}
    agent.interact(key, {"message": "Ret fragten til 20"})
    agent.step(key)
    _, agent = system(tmp_path, models)
    history = agent.versions(key)
    assert len(history["versions"]) == 1
    entry = history["versions"][0]
    assert entry["review"] == receipt["review"] and not agent.get(key).get("review")
    assert "-Fragt 10 kr. Total 110 kr." in entry["changes"]
    assert "+Fragt 20 kr. Total 120 kr." in entry["changes"]
    with pytest.raises(DesktopError):
        agent.review(review)
    restore = dict(review, seq=history["seq"])
    with pytest.raises(DesktopError):
        agent.restore(dict(restore, confirmed=False))
    with pytest.raises(DesktopError):
        agent.restore(dict(restore, version=9))
    agent.restore(restore)
    assert agent.get(key)["version"] == 3 and not agent.get(key).get("review")
    assert old["document"] == file.read_text(encoding="utf-8") == agent.get(key)["document"]
    with pytest.raises(DesktopError):
        agent.restore(restore)
    agent.interact(key, {"message": "Forkort"})
    agent.step(key)
    assert models.seen[-1]["rettelser"] == ["Forkort"] and models.seen[-1]["tidligere_udkast"] == old["draft"]
    agent.remove_work(dict(restore, seq=agent.get(key)["seq"]))
    assert not file.exists()
    with agent.db() as db:
        assert not db.execute("SELECT 1 FROM work_versions WHERE goal=?", (key,)).fetchall()


def test_arian_queue_survives_reload_has_withdraw_and_runs_once(tmp_path):
    models = Models()
    _, agent = system(tmp_path, models)
    key = agent.create({"method": "brief", "message": "Lav et kort"})["agentTask"]
    def correction(mode, text=""):
        return agent.interact(key, {"mode": mode, "seq": agent.get(key)["seq"], "message": text})
    correction("after", "Skift farve")
    with pytest.raises(DesktopError):
        correction("after", "Overskriv kø")
    correction("withdraw")
    correction("after", "Vælg en blå baggrund")
    _, agent = system(tmp_path, models)
    assert agent.get(key)["after"] == "Vælg en blå baggrund"
    models.result = {"text": "Forslag A", "references": []}
    agent.step(key)
    assert agent.get(key)["state"] == "queued" and not agent.get(key).get("after")
    assert not models.seen[-1]["rettelser"]
    models.result = {"text": "Forslag B", "references": []}
    agent.step(key)
    agent.step(key)
    assert agent.get(key)["state"] == "completed" and len(models.seen) == 2
    assert models.seen[-1]["rettelser"] == ["Vælg en blå baggrund"]
    assert models.seen[-1]["tidligere_udkast"] == "Forslag A"
    with pytest.raises(DesktopError):
        correction("after", "For sent")
    correction("now", "Status")
    assert agent.get(key)["state"] == "queued"
    correction("after", "Ikke efter stop")
    agent.interact(key, {"message": "stop"})
    assert not agent.get(key).get("after")


def test_arian_rule_safe_preview_scope_and_revocation(tmp_path):
    models = Models()
    _, agent = system(tmp_path, models)
    models.result = {"text": "Privat aftale", "references": []}
    key = agent.create({"method": "brief", "message": "Fortroligt"})["agentTask"]
    agent.step(key)
    body = dict(method="brief", id=key, confirmed=True, code="flow", seq=agent.get(key)["seq"])
    with pytest.raises(DesktopError):
        agent.change_rule(body)
    agent.interact(key, {"message": "Bestem et skærmforløb. Privat sag 773"})
    agent.step(key)
    history = agent.versions(key)
    assert history["options"][0]["example"] and not history["activeRule"]
    body.update(seq=history["seq"])
    for bad in [{"confirmed":False}, {"code":"Privat sag 773"}, {"method":"draft", "code":"short"}]:
        with pytest.raises(DesktopError):
            agent.change_rule({**body, **bad})
    agent.change_rule(body)
    _, agent = system(tmp_path, models)
    assert agent.rules() == {"brief":"flow"}
    with pytest.raises(DesktopError):
        agent.create({"method":"brief", "expectedRule":None, "message":"Gammel visning"})
    second = agent.create({"method":"brief", "expectedRule":"flow", "message":"Nyt kort"})["agentTask"]
    agent.step(second)
    assert "arbejdsregel" in models.seen[-1]
    assert all(value not in str(models.seen[-1]) for value in ["Privat", "Fortroligt", "773"])
    with pytest.raises(DesktopError):
        agent.change_rule(dict(body, remove=True))
    agent.change_rule(dict(body, remove=True, replace="flow"))
    assert not agent.rules()
    third = agent.create({"method":"brief", "message":"Anden opgave"})["agentTask"]
    assert not agent.get(third).get("methodRule")


def test_arian_versions_paged_and_bound_to_task(tmp_path):
    models = Models()
    _, agent = system(tmp_path, models)
    key = agent.create({"method": "brief", "message": "Første"})["agentTask"]
    other = agent.create({"method": "brief", "message": "Anden"})["agentTask"]
    for i in range(10):
        models.result = {"text": f"Opgave {i}", "references": []}
        if i:
            agent.interact(key, {"message": "Næste"})
        agent.step(key)
    page = agent.versions(key)
    assert [entry["version"] for entry in page["versions"]] == list(range(9, 1, -1))
    tail = agent.versions(key, before=str(page["moreBefore"]))
    assert len(tail["versions"]) == 1 and not tail["moreBefore"]
    assert not agent.versions(other)["versions"]
    with pytest.raises(DesktopError):
        agent.versions(key, before="-42")


def test_arian_document_routes_use_same_task_without_server(tmp_path):
    from sweatcaster.desktop_app import Handler
    models = Models()
    models.result = {"text": "Første kladde", "references": []}
    _, agent = system(tmp_path, models)
    app = SimpleNamespace(agent=agent, models=models, supervisor=SimpleNamespace(status=lambda: {"state":"running"}))
    handler = SimpleNamespace(json=lambda obj, *args: obj)

    def post(path, **body):
        return Handler.write_route(handler, app, "work" + path, body)

    def get(path):
        return Handler.read_route(handler, app, "work" + path, {})

    key = post("", message="Lav en skitse", method="brief", expectedRule=None)["agentTask"]
    seq = get("")["tasks"][0]["seq"]
    post("", id=key, mode="after", seq=seq, message="Ret farven")
    agent.step(key)
    models.result = {"text": "Anden kladde", "references": []}
    agent.step(key)
    versions = get("/" + key + "/versions")
    assert versions["versions"][0]["document"] == "Første kladde"
    post("/review", id=key, seq=versions["seq"], confirmed=True, version=2)
    seq = get("")["tasks"][0]["seq"]
    post("/rule", id=key, seq=seq, method="brief", confirmed=True, code="flow", replace=None)
    methods = get("/skills")["methods"]
    assert [m["id"] for m in methods if m["savedRule"]] == ["brief"]
    post("/restore", id=key, seq=seq, version=1, confirmed=True)
    latest = get("")["tasks"][0]
    assert latest["document"] == "Første kladde" and not latest.get("review")
    post("/remove", id=key, seq=latest["seq"], confirmed=True)
    post("/rule", method="brief", code="flow", remove=True, confirmed=True, replace="flow")
    assert get("")["tasks"] == [] and not any(m["savedRule"] for m in get("/skills")["methods"])

def test_serial_corrections_removal_restart_and_cancel(tmp_path):
    models = Models()
    _, agent = system(tmp_path, models)
    key = agent.create({"method": "brief", "message": "Lav en skitse"})["agentTask"]

    def change(mode, text="", index=0):
        return agent.interact(key, {"mode": mode, "seq": agent.get(key)["seq"], "message": text, "index": index})

    change("after", "Første")
    change("append", "Fjern mig")
    with pytest.raises(DesktopError):
        change("append", "Første")
    change("append", "Anden")
    with pytest.raises(DesktopError):
        change("append", "Ekstra")
    change("withdraw", index=1)
    change("append", "Tredje")
    for n in range(4):
        _, agent = system(tmp_path, models)
        models.result = {"text": "Udkast " + str(n), "references": []}
        agent.step(key)
        assert models.seen[-1]["rettelser"] == ["Første", "Anden", "Tredje"][:n]
        assert agent.get(key)["version"] == n + 1
    assert agent.get(key)["state"] == "completed"
    assert len(agent.versions(key)["versions"]) == 3
    change("now", "Ny retning")
    change("after", "Ikke nu")
    change("append", "Heller ikke nu")
    agent.interact(key, {"message": "stop"})
    assert not agent.get(key).get("after") and not agent.get(key).get("afterQueue")


def test_selection_only_changes_confirmed_span_and_preserves_receipts(tmp_path):
    from sweatcaster.desktop_app import Handler
    models = Models()
    cases, agent = system(tmp_path, models)
    case = cases.action({"action": "create", "title": "Fragt"})["id"]
    cases.ingest(case, "A.txt", "Pris 100 kr. Fragt 20 kr.".encode(), "offer")
    cases.ingest(case, "B.txt", "Pris 200 kr. Fragt 10 kr.".encode(), "offer")
    key = agent.create({"method":"compare", "generation":cases.get(case)["generation"], "caseId":case,
                        "message":"Sammenlign"})["agentTask"]
    models.result = {"text": "🚗 Kort. Kort. Tjek leveringstid.", "references": [1,2]}
    agent.step(key)
    agent.step(key)
    old = agent.get(key)
    agent.review(dict(id=key, confirmed=True, version=1, seq=old["seq"]))
    old = agent.get(key)
    edit = dict(id=key, seq=old["seq"], confirmed=True, version=1, start=8, end=12, selected="Kort", replacement="Klart")
    for bad in (dict(confirmed=False), dict(start=9), dict(selected="kort"), dict(version=0), dict(replacement="Pris 77 kr.")):
        with pytest.raises(DesktopError):
            agent.edit_selection(dict(edit, **bad))
    handler = SimpleNamespace(json=lambda obj, *args: obj)
    Handler.write_route(handler, SimpleNamespace(agent=agent, supervisor=SimpleNamespace(status=lambda: {"state": "running"})),
                        "work/selection", edit)
    _, agent = system(tmp_path, models)
    changed = agent.get(key)
    assert changed["document"] == old["document"].replace("Kort. Kort.", "Kort. Klart.")
    assert changed["version"] == 2 and not changed.get("review") and len(models.seen) == 1
    assert agent.versions(key)["versions"][0]["review"] == old["review"]
    with pytest.raises(DesktopError):
        agent.edit_selection(edit)
    external = tmp_path / "arian-documents" / (key + ".md")
    external.write_text("Min eksterne ændring", encoding="utf-8")
    with pytest.raises(DesktopError):
        agent.edit_selection(dict(edit, version=2, seq=changed["seq"], start=2, end=6))
    with pytest.raises(DesktopError):
        agent.restore(dict(edit, seq=changed["seq"]))
    assert external.read_text(encoding="utf-8") == "Min eksterne ændring"
    assert agent.get(key)["version"] == 2

def test_delivered_prices_are_verified_recalculated_and_retained_through_restore(tmp_path):
    models = Models()
    cases, agent = system(tmp_path, models)
    case = cases.action({"action": "create", "title": "Fragt"})["id"]
    cases.ingest(case, "A.txt", "Pris 1.030,25 kr. Fragt 20 kr. Gebyr 5 kr.".encode(), "offer")
    cases.ingest(case, "B.txt", "Pris 1 050,40 kr. inkl. fragt.".encode(), "offer")
    key = agent.create({"method":"compare", "generation":cases.get(case)["generation"], "caseId":case,
                        "message":"Sammenlign"})["agentTask"]
    models.result = {"text": "B er billigst til 10 kr.\nTjek garantien.", "references": [1,2]}
    agent.step(key)
    agent.step(key)
    first = agent.get(key)
    a, b = [next(i for i,ref in enumerate(first["evidence"]["sources"], 1) if ref["title"] == f"{name}.txt")
            for name in ("A", "B")]
    assert "1.030,25 kr. + fragt 20,00 kr. + gebyr 5,00 kr. = 1.055,25 kr." in first["document"]
    assert f"Lavest ud fra de oplyste beløb · [{b}] · 1.050,40 kr." in first["document"]
    assert "10 kr." not in first["document"] and "Tjek garantien" in first["document"]
    agent.interact(key, {"message":"Ret kun fragten på tilbud A til 10 kr."})
    agent.step(key)
    _, agent = system(tmp_path, models)
    second = agent.get(key)
    assert second["evidence"] == first["evidence"] and second["version"] == 2
    assert "10,00 kr. (din rettelse)" in second["document"]
    assert f"Lavest ud fra de oplyste beløb · [{a}] · 1.045,25 kr." in second["document"]
    agent.interact(key, {"message":"Forkort teksten"})
    agent.step(key)
    assert agent.get(key)["document"] == second["document"]
    agent.restore(dict(id=key, confirmed=True, version=1, seq=agent.get(key)["seq"]))
    agent.interact(key, {"message":"Skriv mere venligt"})
    agent.step(key)
    assert agent.get(key)["document"] == first["document"]
    agent.interact(key, {"message":"Ret fragt til 11 kr."})
    agent.step(key)
    assert agent.get(key)["state"] == "needsInput" and agent.get(key)["document"] == first["document"]
    agent.interact(key, {"message":f"Ret fragt på [{a}] til 11 kr."})
    agent.step(key)
    assert "1.046,25 kr." in agent.get(key)["document"]


@pytest.mark.parametrize("source", ["Pris 300 kr. Fragt beregnes senere.", "Pris 300 kr. plus gebyr. Fri fragt.",
                                  "Pris 300 kr. Fragt 25 kr. eller fragt 10 kr.", "Pris 250 EUR. Fragt 10 kr.",
                                  "Pris 300 kr. ikke inkl. fragt", "Pris 300 kr. Gratis fragt ved køb over 500 kr.",
                                  "Pris 300 kr. ekskl. moms. Fragt 10 kr.", "Pris 300 kr. moms 25 %. Fragt 10 kr."])
def test_uncertain_price_never_wins_or_gains_a_manufactured_total(source):
    from sweatcaster.desktop_skills import comparison_prices
    text, _ = comparison_prices({"evidence":{"sources":[
        {"title":"A","role":"offer","excerpt":source},
        {"title":"B","role":"offer","excerpt":"Pris DKK 500 inkl. fragt."}]}, "events":[]})
    assert "Lavest" not in text and "[1] Kan ikke" in text
    assert "[2] 500,00 kr. + fragt 0,00 kr. = 500,00 kr." in text
