"""Check work filtering and per-bot reactions with the Swift interpreter.

Run python LabChecks/check_character_work.py on a machine with Swift, or use
--docker-image swift:6.2.1 to run offline in a temporary container. Only the
Foundation-only declarations are run, with small fixtures for bot and record
fields. This does not compile an app, run an agent action or render SwiftUI.
"""
import argparse
from pathlib import Path
import subprocess


ROOT = Path(__file__).resolve().parents[1]


def source(path):
    return (ROOT / path).read_text(encoding="utf-8-sig")


def declaration(text, start, end):
    offset = text.index(start)
    return text[offset:text.index(end, offset)]


def probe():
    work = source("EngineLab/LabCharacterWork.swift")
    stage = declaration(work, "private func stage(", "private struct LabCharacterProgress")
    assert "LabCharacterPreview(bot: chat.bot, mood: mood," in stage, "Keep idle pose on an empty work screen"
    record = source("Dependencies/PhoneAgentCore/Sources/PhoneAgentCore/AgentRecord.swift")
    return "\n".join([
        "import Foundation",
        declaration(source("EngineLab/LabHumanPose.swift"), "enum LabHumanMood:", "\n}"), "}",
        "struct AgentRecord {",
        declaration(record, "public enum State:", "    public let id: UUID"),
        "let id: UUID, owner: UUID; var state: State; var updated = Date() }",
        "struct LabBot { var reactions: [String: String]? }",
        source("EngineLab/LabReaction.swift"),
        declaration(source("EngineLab/LabCharacterWork.swift"), "enum LabWorkScope:", "struct LabCharacterWork:"),
        r"""
let owner = UUID(), other = UUID()
let stale = AgentRecord(id: UUID(), owner: owner, state: .queued)
var live = stale
live.state = .running
let hidden = AgentRecord(id: UUID(), owner: other, state: .running)
let approval = AgentRecord(id: UUID(), owner: owner, state: .awaitingApproval)
let done = AgentRecord(id: UUID(), owner: owner, state: .completed)
let older = AgentRecord(id: UUID(), owner: owner, state: .completed, updated: done.updated.addingTimeInterval(-15))
let paused = AgentRecord(id: UUID(), owner: owner, state: .paused)
let help = AgentRecord(id: UUID(), owner: owner, state: .needsHelp)
let all = LabWorkScope.snapshot(owner: owner, stored: [hidden, approval, paused, stale, help, older, done],
                                live: [live, hidden])
precondition(all.count == 6 && all.allSatisfy { $0.owner == owner })
precondition(LabWorkScope.active.ordered(all).map(\.state) == [.running])
precondition(LabWorkScope.completed.ordered(all).map(\.id) == [done.id, older.id])
precondition(Set(LabWorkScope.waiting.ordered(all).map(\.state)) == [.awaitingApproval, .paused, .needsHelp])
precondition(LabWorkScope.overview.ordered(all).prefix(2).map(\.state) == [.running, .awaitingApproval])
precondition(LabWorkScope.mood(for: nil) == .idle)
precondition(LabWorkScope.mood(for: .running) == .working)
precondition(LabWorkScope.mood(for: .completed) == .finished)
precondition(LabWorkScope.mood(for: .awaitingApproval) == .waiting)
precondition(LabWorkScope.mood(for: .needsHelp) == .failed)
precondition(LabWorkScope.mood(for: .paused) == .paused)
let edited = LabBot(reactions: ["working": "finished", "typing": "unknown"])
precondition(edited.reaction(.typing) == .typing)
precondition(edited.reaction(.working) == .finished)
precondition(LabBot().reaction(.working) == .working)
var checked = 0
for event in LabHumanMood.allCases {
    for expression in LabHumanMood.allCases {
        let bot = LabBot(reactions: [event.rawValue: expression.rawValue])
        let allowed = ![.listening, .speaking, .paused, .idle].contains(event) &&
                      ![.listening, .speaking, .paused].contains(expression)
        precondition(bot.reaction(event) == (allowed ? expression : event))
        checked += 1
    }
}
print("PASS: live task updates, bot isolation, approvals, scope ordering and \(checked) reaction pairs")
"""
    ])


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    target = parser.add_mutually_exclusive_group()
    target.add_argument("--docker", help="already running offline Swift container")
    target.add_argument("--docker-image", help="already installed Swift Docker image")
    args = parser.parse_args()
    prefix = []
    if args.docker_image:
        prefix = ["docker", "run", "--rm", "-i", "--network", "none", "--pull", "never", args.docker_image]
    elif args.docker:
        prefix = ["docker", "exec", "-i", args.docker]
    command = [*prefix, "swift", "-swift-version", "5", "-"]
    subprocess.run(command, input=probe().encode("utf-8"), check=True, timeout=90)
