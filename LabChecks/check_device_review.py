"""Source invariants only. No live device or browser claims."""
from pathlib import Path
root = Path(__file__).resolve().parents[1] / "EngineLab"
screen = (root / "LabComputerScreen.swift").read_text(encoding="utf-8")
view = (root / "LabComputerView.swift").read_text(encoding="utf-8")
review = view.split("private struct LabDeviceReview: View")[1]
assert "LabDeviceReview(pc: pc, owner: owner)" in view
assert "LabComputerScreen(owner: owner, pc: pc)" in review
assert "if revealed && phase == .active" in review
assert "LabComputerPairing.request" not in review
assert "results.count < checks.count" in review
assert "live = false" in screen and "SecureField(" in screen
assert "guard phase == .active, live, image != nil, !sending" in screen
assert screen.index("action: key, fields: fields") < screen.index('receipt = "PC-svar')
assert "confirmEnter = true" in screen
print("PASS device review source invariants")

assert 'started > acknowledged' in screen and 'observation.consume(token, digest: digest' in screen
assert 'steps = []; receipt = ""; observation.invalidate()' in screen
assert 'Manuelt bekræftet' in screen
