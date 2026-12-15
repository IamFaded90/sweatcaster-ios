#!/bin/sh
# Exercise the exact Foundation projection from the iPhone app. No app build or accounts.
set -eu
cd /src
file=$(mktemp /tmp/faded-desk.XXXXXX.swift)
trap 'rm -f "$file"' EXIT
printf 'import Foundation\n' > "$file"
sed -n '/^struct DeskWorkItem: /,/^}/p' App/ContinueView.swift >> "$file"
# Reuse the production job, plan, case and phone-state definitions. Omit
# unrelated model data and the renderer-dependent report implementation.
sed -n '/^enum DayPlan {/,/^    struct Busy:/p' App/DayPlan.swift | sed '$d' >> "$file"
printf '}\n' >> "$file"
sed -n '/^struct CaseTracker:/,/^    func nextStep/p' App/CaseTracker.swift | sed '$d' >> "$file"
printf '}\nenum AgentWorkReview { struct Report: Equatable, Codable {} }\n' >> "$file"
sed -n '/^struct AgentWorkspace {/,/^    struct Shortcut:/p' App/AgentWorkspace.swift | sed '$d' >> "$file"
printf '}\nstruct AgentRecord {\n' >> "$file"
sed -n '/^public struct AgentRecord: /,/^    public var context:/p' Dependencies/PhoneAgentCore/Sources/PhoneAgentCore/AgentRecord.swift | sed '1d;$d' >> "$file"
printf 'var updated = Date(); var state: State = .queued; var message = ""\n}\n' >> "$file"
sed -n '/^private extension DeskWorkItem {/,/^}/p' App/ContinueView.swift >> "$file"
cat >> "$file" <<'SWIFT'
let a = UUID(), b = UUID(), lumi = UUID(), removed = UUID(), job = UUID()
let allowed = [a: "Ada", b: "Ada", lumi: "Lumi"]
func entry(_ id: UUID, _ source: DeskWorkItem.Source = .workspace,
           _ state: DeskWorkItem.Group = .queued, _ title: String = "Gennemgå tilbud",
           _ timestamp: Double = 200) -> DeskWorkItem {
    .init(source: source, owner: id, key: job, group: state, title: title, status: state.rawValue,
          channel: "iPhone", updated: Date(timeIntervalSince1970: timestamp))
}
let old = entry(a, .workspace, .working, "Ældre tilbud", 100)
let current = entry(a, .workspace, .done, "Anbefaling", 300)
let values = [current, old, entry(a, .trackedCase, .decision), entry(b), entry(lumi), entry(removed), entry(a, .phone, .paused)]
func visible(_ query: String = "") -> [DeskWorkItem] {
    DeskWorkItem.visible(values, owners: allowed, excluding: lumi, query: query)
}
precondition(visible().count == 4)
precondition(visible().first == current)
precondition(visible().allSatisfy { $0.owner != lumi && $0.owner != removed })
precondition(visible("ældre").isEmpty)
precondition(visible(" ADA ").count == 4)
precondition(visible("ANBEFALING") == [current])
precondition(visible("I kø").first?.owner == b)
precondition(visible("Venter på dig").first?.source == .trackedCase)
precondition(visible("genoptages").first?.source == .phone)
precondition(Set(visible().map(\.id)).count == 4)
precondition(visible() == DeskWorkItem.visible(Array(values.reversed()), owners: allowed, excluding: lumi, query: ""))
print("11 Arbejde checks passed (owners, privacy, search, state, deterministic IDs)")
let exact = entry(a, .workspace, .done, "Café", 100)
let partial = entry(b, .workspace, .done, "Café i Aalborg", 200)
let ranked = DeskWorkItem.visible([partial, exact], owners: allowed, excluding: lumi, query: "cafe")
precondition(ranked == [exact, partial])
print("1 diacritic-insensitive exact-first ranking check passed")
var task = AgentRecord(id: job, owner: a, goal: "Opgave", model: "fixture")
precondition(DeskWorkItem(task).group == .queued)
task.state = .awaitingApproval
precondition(DeskWorkItem(task).group == .decision)
task.state = .needsHelp
precondition(DeskWorkItem(task).group == .decision)
task.cloudProvider = "Eksempel"
precondition(DeskWorkItem(task).channel == "Cloud · Eksempel")
var interrupted = AgentWorkspace.Job(id: job, kind: .computer, prompt: "Gem lokalt", created: .now, state: .running)
precondition(DeskWorkItem(interrupted, owner: a, active: true).group == .working)
precondition(DeskWorkItem(interrupted, owner: a, active: false).group == .paused)
interrupted.submitted = true
precondition(DeskWorkItem(interrupted, owner: a, active: false).group == .waiting)
interrupted.state = .checking
precondition(DeskWorkItem(interrupted, owner: a, active: false).group == .waiting)
var plan = DayPlan.Draft(day: .now, start: .now, end: .distantFuture)
precondition(DeskWorkItem(plan, owner: a) == nil)
plan.tasks = [.init(title: "Send forslag"), .init(title: "Gåtur", skip: true)]
precondition(DeskWorkItem(plan, owner: a)?.group == .decision)
plan.end = .distantPast
precondition(DeskWorkItem(plan, owner: a)?.group == .paused)
plan.tasks[0].receipt = "Godkendt"
precondition(DeskWorkItem(plan, owner: a)?.group == .done)
var record = CaseTracker(botID: b)
precondition(DeskWorkItem(record).group == .decision)
record.mail = .init(requestID: job, accountID: "test", email: "fixture", sentID: "1", threadID: "2", recipient: "test")
precondition(DeskWorkItem(record).group == .waiting)
record.deadline = .distantPast
precondition(DeskWorkItem(record).group == .decision)
record.completedAt = .now
precondition(DeskWorkItem(record).group == .done)
precondition(DeskWorkItem(record).key == record.id && DeskWorkItem(record).owner == b)
print("17 state projections passed (queued, approval, interrupted, PC receipt, plans, deadlines)")
SWIFT
swift "$file"
# Check the navigation wiring separately from the executable assertions.
grep -Fq 'PhoneAgentTaskDetail(id: item.key, owner: item.owner)' App/ContinueView.swift
grep -Fq 'storage: runner.storage, jobID: item.key' App/ContinueView.swift
grep -Fq 'initialCaseID: item.key' App/ContinueView.swift
grep -Fq '$0.id == id && $0.botID == bot.id' App/CaseTrackerView.swift
grep -Fq 'AgentWorkspace(botID: entry.owner).load().files.first { $0.id == entry.key }' App/ContinueView.swift
printf '5 URL-independent navigation checks passed (static)\n'
