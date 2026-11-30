"""Stage local text model catalogue additions without replacing other models."""
import json
from pathlib import Path


def stage_local_model_support(package, staged):
    spec = json.loads((Path(__file__).parent / "qwen35_hauhaucs.json").read_text(encoding="utf-8"))
    path = package / "model_ids.py"
    original = path.read_text(encoding="utf-8")
    source = staged.get(path, (original, original))[1]
    for name, value in (("MODEL_TAGS", spec["tag"]), ("MODEL_LABELS", spec["label"]),
                        ("MODEL_CAPABILITIES", spec["capabilities"])):
        entry = f'    {json.dumps(spec["id"])}: {json.dumps(value, ensure_ascii=False)},\n'
        if entry in source:
            continue
        anchor = name + " = {\n"
        if source.count(anchor) != 1:
            raise ValueError("Unexpected model catalogue; no update applied.")
        source = source.replace(anchor, anchor + entry, 1)
    compile(source, str(path), "exec")
    if source != original:
        staged[path] = (original, source)

    path = package / "ollama_gate.py"
    original = path.read_text(encoding="utf-8")
    source = staged.get(path, (original, original))[1]
    old = 'if payload["model"] in {"qwen3.5:9b", "qwen3.5:4b"}:'
    new = old.replace('"qwen3.5:4b"', '"qwen3.5:4b", ' + json.dumps(spec["tag"]))
    if new not in source:
        if source.count(old) != 1:
            raise ValueError("Unexpected Qwen runtime profile; no update applied.")
        source = source.replace(old, new, 1)
    compile(source, str(path), "exec")
    if source != original:
        staged[path] = (original, source)
