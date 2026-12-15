#!/bin/sh
# Execute the actual Office routing helper with only the inputs it consumes.
# No SwiftUI, app build, account, model, or network access required.
set -eu
cd "$1"
{
    cat <<'SWIFT'
import Foundation
struct VillageBot { let id: UUID; let name: String }
struct VillageLifeBot { let id: String; let displayName: String }
SWIFT
    sed -n '/^enum VillageDeskIdentity {/,/^}/p' App/VillageOfficeView.swift
    cat <<'SWIFT'
let a = VillageBot(id: UUID(uuidString: "ABCDEF00-0000-4000-8000-000000000001")!, name: "Alex")
let b = VillageBot(id: UUID(uuidString: "ABCDEF00-0000-4000-8000-000000000002")!, name: "Alex")
let roster = [a,b]
let simulated = [VillageLifeBot(id: "adam", displayName: "Alex"),
                 VillageLifeBot(id: "local-life-1", displayName: "Alex")]
let workers = roster.map { VillageLifeBot(id: $0.id.uuidString, displayName: $0.name) }
precondition(VillageDeskIdentity.workers(simulated, in: roster).isEmpty)
precondition(VillageDeskIdentity.workers(workers + simulated, in: roster).map(\.id) == workers.map(\.id))
precondition(VillageDeskIdentity.workers(workers, in: [b]).map(\.id) == [b.id.uuidString])
precondition(VillageDeskIdentity.selection(nil, in: [b,a])?.id == b.id)
precondition(VillageDeskIdentity.selection(a.id, in: [b]) == nil)
precondition(VillageDeskIdentity.profile(a.id, in: [b,a])?.id == a.id)
precondition(VillageDeskIdentity.profile(a.id, in: [b]) == nil)
precondition(VillageDeskIdentity.profile(a.id, in: [a,a]) == nil)
let first = VillageDeskIdentity.title(for: a, in: roster)
let second = VillageDeskIdentity.title(for: b, in: roster)
precondition(first != second && first == VillageDeskIdentity.title(for: workers[0], in: workers))
precondition(VillageDeskIdentity.title(for: a, in: [a]) == "Alex")
let task = UUID()
let opened = VillageDeskIdentity.TaskTarget(owner: a.id, id: task)
precondition(opened.id == task && opened.owner == a.id)
precondition(opened != .init(owner: b.id, id: task))
precondition(opened != .init(owner: a.id, id: UUID()))
print("Office routing passed: saved vs demo, simulated residents, missing/duplicate IDs, name and ID prefix collisions, task-owner pairs.")
SWIFT
} | tr -d '\r' | swift -
