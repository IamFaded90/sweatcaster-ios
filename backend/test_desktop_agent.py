import json
import sqlite3
from threading import Event, Thread
from types import SimpleNamespace

import pytest
from sweatcaster.desktop_agent import DesktopAgent, AgentTools, verified_links
from sweatcaster.desktop_memory import PersonalMemory
from sweatcaster.desktop_followups import FollowUps
from sweatcaster.desktop_runtime import DesktopError


class Model:
    def __init__(self, *steps): self.steps, self.contexts = list(steps), []
    def chat(self, messages, **kwargs):
        self.contexts.append(json.loads(messages[-1]["content"]))
        item = self.steps.pop(0)
        if callable(item): item = item()
        return {"model": "fixture", "text": json.dumps({"plan": ["Find fakta", "Skriv resultat"], "reason": "Kontrollerer kilderne", **item})}


def runner(path, model, execute=None, observe=None):
    return DesktopAgent(path, model, PersonalMemory(path / "memory.db"), execute or (lambda *a: {"reply": "Observeret"}),
                        observe or (lambda child: {"result": "kontrolleret"}), lambda child: None)


def test_steps_observe_then_write_and_finish_survive_reload(tmp_path):
    model = Model({"tool": "research", "text": "printer"}, {"tool": "document", "text": "Guide med kilde"}, {"tool": "finish", "text": "Guiden er klar."})
    effects = []
    def execute(tool, args, row):
        effects.append(tool)
        return {"child": {"kind": "studio", "id": "r1"}} if tool == "research" else {"document": args["text"]}
    agent = runner(tmp_path, model, execute)
    key = agent.create({"message": "Undersøg og skriv en guide"})["agentTask"]
    agent.step(key)
    assert agent.get(key)["state"] == "waiting"
    agent.step(key)
    assert effects == ["research"]
    agent._poll(agent.get(key))
    agent.step(key); agent.step(key)
    assert effects == ["research", "document"]
    assert agent.get(key)["state"] == "completed"
    restored = runner(tmp_path, Model())
    assert restored.get(key)["document"] == "Guide med kilde"
    assert "kontrolleret" in json.dumps(model.contexts[1])


def test_correction_during_inference_prevents_old_action(tmp_path):
    entered, leave = Event(), Event()
    def slow():
        entered.set(); assert leave.wait(5)
        return {"tool": "research", "text": "HP"}
    effects = []
    model = Model(slow, {"tool": "ask", "text": "Brother?"})
    agent = runner(tmp_path, model, lambda *args: effects.append(args) or {})
    key = agent.create({"message": "Find HP-driver"})["agentTask"]
    t = Thread(target=agent.step, args=(key,)); t.start(); assert entered.wait(3)
    agent.interact(key, {"message": "Jeg mente Brother"}); leave.set(); t.join(5)
    assert effects == []
    agent.step(key)
    assert "Brother" in json.dumps(model.contexts[-1])


def test_pausing_during_dispatch_preserves_result_without_resuming(tmp_path):
    entered, leave = Event(), Event()
    def execute(*args):
        entered.set(); assert leave.wait(5)
        return {"child": {"kind": "studio", "id": "real-child"}}
    agent = runner(tmp_path, Model({"tool": "research", "text": "printer"}), execute)
    stopped = []; agent.stop_child = stopped.append
    key = agent.create({"message": "Find driver"})["agentTask"]
    t = Thread(target=agent.step, args=(key,)); t.start(); assert entered.wait(3)
    agent.interact(key, {"message": "vent"}); leave.set(); t.join(5)
    assert agent.get(key)["state"] == "paused"
    assert stopped == [{"kind": "studio", "id": "real-child"}]


def test_approval_is_specific_and_not_replayed_after_restart(tmp_path):
    effects = []
    def execute(tool, args, row):
        effects.append(tool)
        return {"confirmation": {"id": "specific", "title": "Installér valgt program"}} if tool == "diagnose" else {"reply": "Installed"}
    agent = runner(tmp_path, Model({"tool": "diagnose", "text": "install"}), execute)
    key = agent.create({"message": "Find program"})["agentTask"]
    agent.step(key)
    with pytest.raises(DesktopError): agent.interact(key, {"confirmation": "different"})
    assert effects == ["diagnose"]
    agent.start_worker(); agent.close()
    assert agent.get(key)["state"] == "paused"
    with pytest.raises(DesktopError): agent.interact(key, {"confirmation": "specific"})
    assert effects == ["diagnose"]


def test_calendar_is_draft_until_user_says_save(tmp_path):
    effects = []
    def execute(tool, args, row):
        effects.append(tool)
        return {"agendaDraft": {"id": "agenda-1", "title": "Ring"}} if tool == "calendar" else {"agendaReceipt": {"id": "agenda-1"}}
    agent = runner(tmp_path, Model({"tool": "calendar", "text": "mind mig"}), execute)
    key = agent.create({"message": "Planlæg dagen"})["agentTask"]
    agent.step(key)
    assert effects == ["calendar"] and agent.get(key)["state"] == "approval"
    agent.interact(key, {"message": "gem den"})
    assert effects == ["calendar", "approved"]


def test_duplicate_actions_and_missing_child_are_visible(tmp_path):
    model = Model(*[{"tool": "research", "text": "printer"}] * 2)
    agent = runner(tmp_path, model)
    key = agent.create({"message": "Find printer"})["agentTask"]
    agent.step(key); agent.step(key)
    assert agent.get(key)["state"] == "needsInput"
    assert "gentagelsen" in agent.get(key)["events"][-1]["text"]


def test_memory_migrates_with_source_edit_overrides_and_forget(tmp_path):
    path = tmp_path / "old.db"
    with sqlite3.connect(path) as db:
        db.execute("CREATE TABLE preference(id INTEGER PRIMARY KEY,text TEXT UNIQUE NOT NULL)")
        db.execute("INSERT INTO preference VALUES(1,'Lange forklaringer')")
    memory = PersonalMemory(path)
    assert memory.list()["memories"][0]["source"] == "Tidligere gemt præference"
    memory.action({"action": "edit", "id": 1, "text": "Korte forklaringer"})
    assert memory.context() == ["Korte forklaringer"]
    assert memory.list()["memories"][0]["previous"] == "Lange forklaringer"
    memory.action({"action": "remove", "id": 1})
    assert memory.context() == []


def test_generated_documents_only_link_to_observed_sources():
    events=[{"kind":"observation","text":json.dumps({"sources":[{"url":"https://brother.example/guide"}]})}]
    text="[Bilag](file://localhost/Users/Arian/offer.txt) [Guide](https://brother.example/guide) https://madeup.example/path"
    clean=verified_links(text,events)
    assert "file:" not in clean and "madeup.example" not in clean
    assert "[Guide](https://brother.example/guide)" in clean and "Bilag" in clean


def test_followup_baseline_new_mail_retry_and_pause(tmp_path):
    ids, attached, notes, compared = ["old"], [], {}, []
    def action(body):
        if body["action"] == "mailSearch": return {"messages": [{"id": key} for key in ids]}
        assert body["role"] == "auto"
        attached.append(body["messageID"])
        return {"attachedRole": "offer", "criteria": ["krav"]}
    def compare(key):
        compared.append(key)
        if len(compared) == 1: raise RuntimeError("model busy")
    cases = SimpleNamespace(action=action, get=lambda key: {"criteria": ["krav"]}, compare=compare,
                            store=SimpleNamespace(note=lambda key, kind, value, rid: notes.update({rid:value})))
    clock = [1000]
    watch = FollowUps(tmp_path, cases, clock=lambda: clock[0])
    key = watch.action({"action": "create", "query": "from:shop@example.org", "caseId": "case"})["watches"][0]["id"]
    watch.tick(); assert not attached
    ids.insert(0,"new"); clock[0] += 301
    watch.tick(); assert attached == ["new"] and not notes
    clock[0] += 1000; watch.tick(); assert len(notes) == 1
    clock[0] += 301; watch.tick(); assert len(notes) == 1 and len(attached) == 2
    watch.action({"action": "pause", "id": key}); ids.insert(0,"later")
    clock[0] += 301; watch.tick(); assert len(attached) == 2
