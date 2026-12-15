#!/bin/sh
# Local Swift 6.2 on Linux. Mount the repo read-only at /src, use --network none.
# Foundation checks, instrumented model lookups and syntax only. No iOS app.
set -eu
cd /src
tmp=$(mktemp -d /tmp/faded-performance.XXXXXX)
trap 'rm -rf "$tmp"' EXIT
cat > "$tmp/Roster.swift" <<'SWIFT'
import Foundation
enum PhoneModels {
    struct Option { var id: String }
    static let selectionKey = "test-default"
    static func agentModelKey(_ owner: UUID) -> String { owner.uuidString }
    static var installed: Set<String> = ["fallback", "personal"]
    static var reads = [String:Int]()
    static var catalogScans = 0
    static var textOptions: [Option] {
        catalogScans += 1
        return ["absent", "fallback"].map { Option(id: $0) }
    }
    static func isReady(_ id: String) -> Bool {
        reads[id, default: 0] += 1
        return installed.contains(id)
    }
    static func selectionID(for id: String) -> String { id }
}
extension PhoneModels {
SWIFT
sed -n '/^    @MainActor static func readyTextModel(for /,/^    @MainActor static func preferredVisionModel/p' App/OfflineAgentModels.swift | sed '$d' >> "$tmp/Roster.swift"
cat >> "$tmp/Roster.swift" <<'SWIFT'
}
await MainActor.run {
let team = (0..<40).map { _ in UUID() }
UserDefaults.standard.set("absent", forKey: PhoneModels.selectionKey)
UserDefaults.standard.set("personal", forKey: PhoneModels.agentModelKey(team[0]))
let models = PhoneModels.readyTextModels(for: team)
precondition(models.count == 40 && models[team[0]] == "personal")
precondition(team.dropFirst().allSatisfy { models[$0] == "fallback" })
precondition(PhoneModels.catalogScans == 1 && PhoneModels.reads == ["absent":1,"personal":1,"fallback":1])
PhoneModels.installed.remove("personal")
precondition(PhoneModels.readyTextModel(for: team[0]) == "fallback")
PhoneModels.installed.removeAll()
precondition(PhoneModels.readyTextModels(for: team).isEmpty)
PhoneModels.installed.insert("new")
UserDefaults.standard.set("new", forKey: PhoneModels.selectionKey)
precondition(PhoneModels.readyTextModel(for: team[0]) == "new")
print("40 owners, 3 checks, 1 catalog scan. Updates visible on next request.")
}
SWIFT
swift -swift-version 5 "$tmp/Roster.swift"
for suite in check_chat_reading check_chat_reply check_local_chat_models check_local_model_handoff MediaPerformanceChecks check_phone_memory check_appearance_motion check_village_life; do
    echo "RUN $suite"
    tr -d '\r' < "tools/$suite.sh" > "$tmp/$suite.sh"
    sh "$tmp/$suite.sh"
done
swiftc -frontend -parse -swift-version 5 App/*.swift
echo 'Performance checks and syntax passed.'
