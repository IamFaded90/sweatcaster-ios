from pathlib import Path
src = Path(__file__).resolve().parents[1] / "EngineLab"
shortcut = (src / "LabChatShortcut.swift").read_text(encoding="utf-8")
view = (src / "LabView.swift").read_text(encoding="utf-8")
assert "text.utf8.count <= 64_000" in shortcut
assert "guard inbox.review == nil" in shortcut
assert "inbox.review = .init(text: text)" in shortcut
assert "role: .destructive) { finish { dismiss() } }" in shortcut
sheet = view.split(".sheet(item: $shortcutInbox.review)")[1].split(".onChange(of: shortcutInbox")[0]
assert "shortcutInbox.review?.id == item.id" in sheet
assert sheet.index("chat.draft += item.text") < sheet.index("shortcutInbox.review = nil")
assert "chat.send" not in sheet and "chat.send" not in shortcut
print("PASS shortcut review source invariants")
