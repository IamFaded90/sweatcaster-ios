import pytest

from sweatcaster import desktop_opencode
from sweatcaster.desktop_helpers import DesktopHelpers, apply
from sweatcaster.desktop_runtime import DesktopError


def test_accept_only_after_unseen_fixture_passes(tmp_path, monkeypatch):
    helper = DesktopHelpers(tmp_path, object())
    monkeypatch.setattr(desktop_opencode, "executable", lambda:"opencode")
    def propose(models, program, packet, **kwargs):
        assert "456" not in repr(packet)
        return {"steps":[{"op":"after", "value":"#"}]}
    monkeypatch.setattr(desktop_opencode, "propose", propose)
    examples = [{"input":"Ordre #123","output":"123"},{"input":"Ordre #456","output":"456"}]
    new = helper.action({"action":"create","goal":"Find numre efter #","examples":examples})
    assert helper.action({"action":"run","id":new["id"],"text":"Ordre #900"}) == {"result":"900"}
    examples[1]["output"] = "andet"
    with pytest.raises(DesktopError):
        helper.action({"action":"create","goal":"Numre","examples":examples})
    assert len(helper.list()["helpers"]) == 1
    helper.action({"action":"remove","id":new["id"]})
    assert not helper.list()["helpers"]


def test_refuse_unknown_operations_or_excessive_growth():
    with pytest.raises(DesktopError):
        apply([{"op":"shell", "value":"x"}], "y")
    with pytest.raises(DesktopError):
        apply([{"op":"replace","value":"x","with":"a"*100}], "x"*1000)


def test_recipe_list_is_accepted_for_helpers_only():
    import json
    steps = [{"op": "trim"}]
    reply = json.dumps({"type": "text", "part": {"text": json.dumps(steps)}}).encode()
    assert desktop_opencode._completion(reply, array_key="steps") == {"steps": steps}
    with pytest.raises(DesktopError):
        desktop_opencode._completion(reply)


def test_sorted_examples_cannot_override_user_request_to_keep_order(tmp_path, monkeypatch):
    helper = DesktopHelpers(tmp_path, object())
    monkeypatch.setattr(desktop_opencode, "executable", lambda: "opencode")
    monkeypatch.setattr(desktop_opencode, "propose", lambda *_, **kw: {"steps": [{"op": "unique"}, {"op": "sort"}]})
    recipe = helper.action({"action": "create", "goal": "Fjern dubletter. Behold rækkefølgen.",
                            "examples": [{"input": "a\na\nb", "output": "a\nb"},
                                         {"input": "m\nn\nn", "output": "m\nn"}]})
    assert helper.action({"action": "run", "id": recipe["id"], "text": "z\na\nz"}) == {"result": "z\na"}
