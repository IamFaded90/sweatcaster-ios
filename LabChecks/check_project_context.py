"""Source checks only. Run device scenarios separately."""
from pathlib import Path
src = Path(__file__).resolve().parents[1] / "EngineLab"
directory = (src / "LabDirectory.swift").read_text(encoding="utf-8")
nav = (src / "LabNavigation.swift").read_text(encoding="utf-8")
library = nav.split("private struct LabProjectLibrary:",1)[1].split("struct LabBots:",1)[0]
assert "var projectName: String?" in directory
project = directory.split("mutating func project(",1)[1].split("mutating func addThread",1)[0]
assert project.count("guard owner == active") == 2
assert "try editThread(thread)" in project and "try editBot(owner)" in project
assert "bot.threads[index].projectName = nil" in project
assert "removeAll" not in project
assert "project == nil || $0.projectName == project" in nav
for condition in ("chat.bot.id == owner", "chat.bot.selected == thread", "record.owner == owner",
                  "record.state == .completed", "record.isSharedExcerpt != true",
                  "$0.projectName == name && $0.archived != true", "ids.contains(record.conversationID",
                  "record.readSharedFiles", "seen.insert(file.id).inserted", "chat.connection == nil",
                  "entries.contains(where:", "chat.attachment = file.text"):
    assert condition in library, condition
assert "record.context" not in library and "chat.send(" not in library
print("A18/A19 source contracts passed; device validation pending.")
