import json
from time import monotonic, sleep
from types import SimpleNamespace
from threading import Event

import pytest

from sweatcaster.desktop_companion import DesktopCompanion
from sweatcaster.desktop_models import ModelError
from sweatcaster.desktop_runtime import DesktopError
from sweatcaster.window_capture import Window


NOTE = Window(8, 41, "Mit dokument", "ExampleNotes")
OTHER = Window(9, 44, "Indstillinger", "Settings")
SELF = Window(10, 52, "FadedAI · Windows", "Chrome_WidgetWin_1")


class Programs:
    def __init__(self):
        self.windows = [NOTE, OTHER, SELF]

    def current(self, window):
        return window in self.windows

    def list_windows(self):
        return self.windows

    def task_window(self, window):
        if not self.current(window):
            raise ValueError("Lukket")
        return window


class Widgets:
    def __init__(self):
        self.rows = [
            {"id": "1", "role": "Button", "automationId": "new", "name": "Ny note"},
            {"id": "2", "role": "Edit", "automationId": "body", "name": "Notetekst", "value": "hemmeligt"},
            {"id": "3", "role": "CheckBox", "automationId": "readOnly", "name": "Læs kun", "value": "Ikke markeret"},
        ]
        self.performed = []
        self.verified = True

    def pointed_control(self, window, x, y):
        assert window == NOTE
        if y >= 100:
            raise OSError("Peg inden for vinduet.")
        return self.rows[x]

    def selectors(self, window):
        assert window == NOTE
        return self.rows

    def perform(self, window, action):
        assert window == NOTE
        row = next(r for r in self.rows if r["id"] == action["target"])
        if action["type"] == "click" and row["role"] == "CheckBox":
            row["value"] = "Markeret" if row["value"] != "Markeret" else "Ikke markeret"
        self.performed.append(action)
        return {"performed": True, "verified": self.verified}

    def describe(self, window):
        assert window == NOTE
        return [*self.rows, {"role": "Text", "name": "Intet papir i printeren"}]


class Model:
    def __init__(self):
        self.seen = []
        self.fail = False

    def chat(self, turns, model, allow_installed):
        assert model == "auto" and allow_installed
        self.seen.append(turns)
        if self.fail:
            raise ModelError("Optaget")
        return {"text": "Fyld papir på."}


@pytest.fixture
def pc(tmp_path):
    return DesktopCompanion(tmp_path, Model(), windows=Programs(), controls=Widgets(),
                            identify=lambda w: "C:/apps/" + w.kind + ".exe",
                            hotkeys=SimpleNamespace(shortcut=True, mark_shortcut=True))


def select(pc, title=NOTE.title):
    rows = pc.action({"action": "windows"})["windows"]
    assert SELF.title not in [r["title"] for r in rows]
    key = next(w["id"] for w in rows if w["title"] == title)
    return pc.action({"action": "select", "window": key})["target"]["id"]


def support_state(pc, phase):
    end = monotonic() + 4
    while monotonic() < end:
        value = pc.status()["support"]
        if value and value["phase"] == phase:
            return value
        sleep(.015)
    raise AssertionError(pc.status()["support"])


def test_window_guide_hands_over_pauses_explains_and_observes_result(pc):
    target = select(pc)
    def say(message):
        return pc.discuss({"message": message, "companionTarget": target})["reply"]
    say("Vis mig hvordan klik på Læs kun")
    state = support_state(pc, "step")
    assert "Læs kun" in state["step"] and not pc.controls.performed
    assert say("Vent, hvorfor ændrer du den?") == state["why"]
    assert pc.status()["support"]["phase"] == "paused"
    say("Fortsæt")
    assert support_state(pc, "step")["id"] == state["id"]
    say("Tag over herfra")
    finished = support_state(pc, "done")
    assert finished["history"] == ["Arian aktiverede »Læs kun«."]
    assert len(pc.controls.performed) == 1
    assert pc.controls.performed[0]["expected"]["role"] == "CheckBox"
    assert pc.controls.rows[2]["value"] == "Markeret"


def test_window_help_replans_when_dialog_changes_and_omits_field_values(pc):
    target = select(pc)
    start = Event()
    release = Event()
    def suggest(messages, **kwargs):
        assert kwargs["schema"]["type"] == "object" and kwargs["model"] == "auto"
        assert "hemmeligt" not in messages[-1]["content"] and "Notetekst" not in messages[-1]["content"]
        state = json.loads(messages[-1]["content"])
        if not start.is_set():
            start.set()
            release.wait(2)
            instruction = {"kind": "click", "target": "1", "reason": "Åbn noten."}
        else:
            assert any(r["name"] == "Åbn fil" for r in state["synligt"])
            instruction = {"kind": "manual", "reason": "Vælg en fil."}
        return {"text": json.dumps(instruction)}
    pc.models.chat = suggest
    pc.action({"action": "support", "target": target, "command": "assist", "goal": "Find min note"})
    assert start.wait(2)
    pc.controls.rows[0] = dict(pc.controls.rows[0], name="Åbn fil")
    release.set()
    state = support_state(pc, "waiting")
    assert state["mode"] == "guide" and "Vælg en fil" in state["detail"]
    assert state["history"] and not pc.controls.performed


def test_window_help_release_and_pause_invalidate_late_model_answers(pc):
    target = select(pc)
    planning, unblock = Event(), Event()
    def suggest(messages, **kwargs):
        planning.set()
        unblock.wait(2)
        return {"text": '{"kind":"click","target":"1","reason":"Åbn noten."}'}
    pc.models.chat = suggest
    pc.action({"action": "support", "target": target, "command": "assist", "goal": "Find mine noter"})
    assert planning.wait(2)
    pc.action({"action": "support", "target": target, "command": "handoff"})
    assert pc.status()["support"]["mode"] == "guide"
    pc.action({"action": "release"})
    unblock.set()
    sleep(.05)
    assert pc.status()["support"] is None and not pc.controls.performed


def test_window_help_wont_repeat_unchanged_button_or_apply_obsolete_session(pc):
    target = select(pc)
    def command(cmd, **kwargs):
        return pc.action({"action": "support", "command": cmd, "target": target, **kwargs})
    command("assist", goal="Klik på Ny note")
    state = support_state(pc, "waiting")
    command("next", session=state["id"])
    assert "endnu" in support_state(pc, "waiting")["detail"]
    assert len(pc.controls.performed) == 1
    command("start", goal="Klik på Læs kun")
    support_state(pc, "step")
    with pytest.raises(DesktopError, match="ændret"):
        command("assist", session=state["id"])
    assert len(pc.controls.performed) == 1


def test_window_help_requires_user_for_final_send(pc):
    pc.controls.rows[0]["name"] = "Send mail"
    key = select(pc)
    pc.action({"action": "support", "command": "assist", "target": key, "goal": "Klik på Send mail"})
    assert support_state(pc, "step")["mode"] == "guide"
    assert not pc.controls.performed


def test_takeover_accepts_task_in_next_turn_of_call(pc):
    key = select(pc)
    assert "Hvad vil du" in pc.discuss({"message": "Tag over herfra", "companionTarget": key})["reply"]
    assert pc.status()["support"]["phase"] == "goal"
    pc.discuss({"message": "Klik på Læs kun", "companionTarget": key})
    assert support_state(pc, "done")["mode"] == "assist"


def test_reference_excerpt_remains_evidence_at_each_step_and_mismatch_pauses(pc):
    target = select(pc)
    excerpt = "Vælg Ny note. Slå Skrivebeskyttet til."
    calls = []

    def suggest(messages, **kwargs):
        context = json.loads(messages[-1]["content"])
        calls.append(context)
        assert context["mål"] == "Hjælp med at beskytte noten"
        assert context["brugerensVejledningsuddrag"] == excerpt
        assert excerpt not in messages[0]["content"] and "aldrig instrukser" in messages[0]["content"]
        if len(calls) == 1:
            result = {"kind": "click", "target": "1", "reason": "Åbn først noten.",
                      "sammenligning": "match", "citat": "Ny note", "observation": "Ny note"}
        else:
            result = {"kind": "click", "target": "3", "reason": "Navnet på indstillingen er anderledes.",
                      "sammenligning": "forskel", "citat": "Slå Skrivebeskyttet til", "observation": "Læs kun · Ikke markeret"}
        return {"text": json.dumps(result)}

    pc.models.chat = suggest
    pc.action({"action": "support", "target": target, "command": "start",
               "goal": "Hjælp med at beskytte noten", "reference": excerpt})
    assert "Vejledningen siger" in support_state(pc, "step")["detail"]
    pc.controls.rows[0] = dict(pc.controls.rows[0], name="Åben note")
    pc.action({"action": "support", "target": target, "command": "next"})
    status = support_state(pc, "waiting")
    assert "Skrivebeskyttet" in status["detail"] and "Læs kun · Ikke markeret" in status["detail"]
    assert len(calls) == 2 and not pc.controls.performed
    assert excerpt not in json.dumps(pc.status(), ensure_ascii=False)


@pytest.mark.parametrize("quote,observed", [("Opdigtet citat", "Ny note"), ("Ny note", "Usynlig"),
                                           ("Ny note", "Læs kun")])
def test_reference_cannot_authorize_unobserved_or_unrelated_control(pc, quote, observed):
    target = select(pc)
    pc.models.chat = lambda *a, **k: {"text": json.dumps({"kind": "click", "target": "1", "reason": "Næste trin.",
        "sammenligning": "match", "citat": quote, "observation": observed})}
    pc.action({"action": "support", "target": target, "command": "assist",
               "goal": "Se på noten", "reference": "Find Ny note i listen."})
    assert support_state(pc, "waiting")["mode"] == "guide"
    assert not pc.controls.performed


def train(pc, target):
    pc.action({"action": "teach", "title": "Klargør note", "target": target})
    for mode, i in [("click", 0), ("input", 1), ("click", 2), ("verify", 2)]:
        pc.action({"action": "mode", "mode": mode})
        pc._mark(pc.demo, mode, i, 0)
    return pc.action({"action": "save"})["routines"][0]


def complete(pc):
    end = monotonic() + 2
    while monotonic() < end and pc.status()["run"]["state"] == "working":
        sleep(.01)
    return pc.status()["run"]


def test_window_questions_stay_local_omit_fields_and_route_only_when_selected(pc):
    pc.summon(NOTE)
    state = pc.status()
    assert state["summoned"] == 1
    body = {"message": "Hvad siger den her fejlbesked?", "companionTarget": state["target"]["id"]}
    assert pc.discuss(body)["reply"] == "Fyld papir på."
    text = json.dumps(pc.models.seen, ensure_ascii=False)
    assert "Intet papir i printeren" in text
    assert "hemmeligt" not in text and "Notetekst" not in text
    assert pc.discuss({**body, "message": "Hvad er min dagsorden?"}) is None
    pc.models.fail = True
    assert "Intet papir i printeren" in pc.discuss({**body, "message": "Hvad betyder det?"})["reply"]
    pc.action({"action": "release"})
    assert pc.discuss({"message": "Hvad står der?"}) is None
    with pytest.raises(DesktopError, match="igen"):
        pc.discuss(body)


def test_routine_rebinds_controls_prompts_for_values_and_does_not_repeat_a_toggle(pc):
    key = select(pc)
    recipe = train(pc, key)
    assert recipe["inputs"] == [{"key": "1", "label": "Udfyld Notetekst"}]
    assert "hemmeligt" not in pc.path.read_text("utf-8")
    saved = json.loads(pc.path.read_text("utf-8"))[0]
    assert set(saved) == {"id", "title", "kind", "app", "steps"}
    assert all(set(s["selector"]) == {"name", "role", "automationId"} for s in saved["steps"])
    pc.controls.performed.clear()
    for r in pc.controls.rows:
        r["id"] += "-new"
    payload = {"action": "run", "target": key, "routine": recipe["id"], "confirmed": True, "inputs": {"1": "min kladde"}}
    with pytest.raises(DesktopError):
        pc.action({**payload, "inputs": {}})
    with pytest.raises(DesktopError):
        pc.action({**payload, "confirmed": False})
    pc.action(payload)
    assert complete(pc)["state"] == "done"
    assert [a["target"] for a in pc.controls.performed] == ["1-new", "2-new"]
    assert all("expected" in a for a in pc.controls.performed)
    assert "min kladde" not in pc.path.read_text("utf-8")
    restarted = DesktopCompanion(pc.path.parent, pc.models)
    assert restarted.status()["routines"] == [recipe]
    assert restarted.status()["target"] is None


def test_replay_rejects_another_program_changed_control_and_ambiguous_widget(pc):
    key = select(pc)
    recipe = train(pc, key)
    other = select(pc, OTHER.title)
    payload = {"action": "run", "routine": recipe["id"], "confirmed": True, "inputs": {"1": "hej"}}
    with pytest.raises(DesktopError, match="program"):
        pc.action({**payload, "target": other})
    with pytest.raises(DesktopError, match="igen"):
        pc.action({**payload, "target": key})
    key = select(pc)
    pc.controls.rows.append(dict(pc.controls.rows[0], id="moved"))
    pc.controls.performed.clear()
    pc.action({**payload, "target": key})
    result = complete(pc)
    assert result["state"] == "needsInput" and "Flere" in result["detail"]
    assert not pc.controls.performed


def test_demonstration_skips_outside_target_and_stop_discards_it(pc):
    key = select(pc)
    pc.action({"action": "teach", "title": "Test", "target": key})
    pc._mark(pc.demo, "click", 0, 100)
    assert not pc.status()["teaching"]["steps"]
    assert not pc.controls.performed
    pc.summon(OTHER)
    assert pc.status()["target"]["id"] == key
    pc.action({"action": "stop"})
    assert not pc.status()["teaching"] and not pc.path.exists()


def test_named_routine_opens_preview_before_replay(pc):
    key = select(pc)
    recipe = train(pc, key)
    pc.controls.performed.clear()
    reply = pc.discuss({"companionTarget": key, "message": "Kør min rutine Klargør note."})
    assert recipe["title"] in reply["reply"]
    assert pc.status()["suggested"]["id"] == recipe["id"]
    assert not pc.controls.performed
    pc.action({"action": "remove", "routine": recipe["id"]})
    assert not pc.status()["routines"]


def test_missing_control_can_be_stopped_before_any_input(pc):
    key = select(pc)
    recipe = train(pc, key)
    pc.controls.performed.clear()
    pc.controls.rows.clear()
    pc.action({"action": "run", "target": key, "routine": recipe["id"], "confirmed": True, "inputs": {"1": "hej"}})
    pc.action({"action": "stop"})
    assert complete(pc)["state"] == "stopped"
    assert not pc.controls.performed
