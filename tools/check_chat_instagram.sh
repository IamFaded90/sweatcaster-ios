#!/bin/sh
# Linux Swift control-flow test. Only the UI, data store and attachment bytes
# are fixtures. Includes the real route, gates, revalidation and confirmation.
set -eu
cd "$(dirname "$0")/.."
swiftc -frontend -parse App/ChatView.swift App/ChatUtilitySheets.swift App/ChatComposer.swift App/ChatTransport.swift
tmp=$(mktemp -d)
trap 'rm -f "$tmp/check.swift"; rmdir "$tmp"' EXIT
# The route must run before any previously supported send paths.
awk '/func send\(via requested:/{armed=1} armed&&/presentInstagramHandoffIfNeeded\(message\).*return/{gate=1}
     armed&&/if isMethod \{/{exit !gate} END{if (!gate) exit 1}' App/ChatTransport.swift
grep -qF '.sheet(item: $instagramRequest)' App/ChatView.swift
grep -qF 'instagramPrompt: request.prompt, instagramPhoto: request.photo?.data' App/ChatUtilitySheets.swift
{
    echo 'import Foundation'
    echo 'enum AgentChatAction { enum Kind { case instagramPost, instagramPlans, instagramAccount } }'
    echo 'enum AgentActionIntent {'
    sed -n '/^    static func normalize(_ text:/,/^    }[[:space:]]*$/p' App/AgentChatIntent.swift
    echo '}'
    sed -n '/^enum AgentInstagramIntent {/,/^    }[[:space:]]*$/p' App/AgentInstagramPost.swift
    echo '}'
    cat App/AssistantPreferenceSemantics.swift
    echo
    sed -n '/^enum ChatInstagramPolicy {/,/^@MainActor private struct ChatInstagramChooser:/p' App/ChatUtilitySheets.swift | sed '$d'
    cat <<'SWIFT'
struct VillageBot: Equatable {
    static let lumiID = UUID()
    let id: UUID
    var name: String
}
class MigratedAppData {
    static let shared = MigratedAppData()
    var roster: [VillageBot] = []
    func loadBots() -> Result<[VillageBot], Error> { .success(roster) }
}
class LiveAPI {}
struct ChatInstagramChooser {
    let request: ChatInstagramHandoff
    let api: LiveAPI?
    let stillCurrent: () -> Bool
    var choices: [VillageBot] = []
    var selected, confirmed: VillageBot?
    var problem: String?
SWIFT
    sed -n '/^    private func reload() {/,/^}[[:space:]]*$/p' App/ChatUtilitySheets.swift | sed 's/private func/mutating func/'
    cat <<'SWIFT'
// Value semantics match the SwiftUI view, with a reference store behind its state.
class State {
    var sessionID = UUID(), preferenceOwnerID = ChatView.mainPreferenceOwnerID
    var stagedPhoto: ChatView.DroppedPhoto?
    var draft = ""
    var instagramRequest: ChatInstagramHandoff?
}
struct ChatView {
    struct DroppedPhoto { let id = UUID(); let data: Data }
    static let mainPreferenceOwnerID = UUID()
    struct Dictation { var active = false }
    var task, documentImportTask, imageRevision, attachedQuote, attachedDocument, attachedNote, api: Any?
    var ownerNeedsSelection = false, demo = false, photoImportBusy = false
    var dictation = Dictation()
    let state = State()
    var sessionID: UUID { state.sessionID }
    var preferenceOwnerID: UUID { state.preferenceOwnerID }
    var stagedPhoto: DroppedPhoto? { state.stagedPhoto }
    var draft: String { state.draft }
    var instagramRequest: ChatInstagramHandoff? {
        get { state.instagramRequest }
        nonmutating set { state.instagramRequest = newValue }
    }
    var chatNotice: String { get { "" } nonmutating set {} }
    var composerFocused: Bool { get { false } nonmutating set {} }
SWIFT
    sed -n '/^    private var hasOtherInstagramInput:/,/^    func importChatDocument/p' App/ChatUtilitySheets.swift |
        sed '$d;s/-> some View/-> ChatInstagramChooser/'
    cat <<'SWIFT'
}
var checks = 0
func check(_ value: Bool, _ info: String = "", line: Int = #line) {
    if !value { print("FAIL at extracted line \(line) \(info.prefix(90))"); exit(1) }
    checks += 1
}
let prompt = "Jeg vil have en bot som skal kunne styre en Instagram konto for mig og poste af min Pokémon-samling"
let bytes = Data([1, 2, 3])
func chat() -> ChatView {
    let v = ChatView()
    v.state.draft = prompt
    v.state.stagedPhoto = .init(data: bytes)
    return v
}
for text in ["Hvordan laver jeg opslag på Instagram?", "Forklar Instagram", "Skriv ikke et opslag på Instagram",
             "Hvad betyder “Lav et opslag på Instagram”?", "Fortæl om Pokémon", "Oversæt post på Instagram"] {
    let v = chat()
    check(!v.presentInstagramHandoffIfNeeded(text) && v.instagramRequest == nil, text)
}
for change in 0..<8 {
    var v = chat()
    switch change {
    case 0: v.demo = true
    case 1: v.state.preferenceOwnerID = VillageBot.lumiID
    case 2: v.attachedDocument = true
    case 3: v.attachedQuote = true
    case 4: v.imageRevision = true
    case 5: v.attachedNote = true
    case 6: v.photoImportBusy = true
    default: v.task = true
    }
    check(v.presentInstagramHandoffIfNeeded(prompt) && v.instagramRequest == nil)
    check(v.draft == prompt && v.stagedPhoto?.data == bytes)
}
for text in [prompt + " med kodeord KAT", prompt + String(repeating: "x", count: 1200),
             "Åbn Instagram-konto", "Vis mine planlagte Instagram-opslag"] {
    let v = chat()
    check(v.presentInstagramHandoffIfNeeded(text) && v.instagramRequest == nil, text)
}
let plain = ChatView()
plain.state.draft = "Vis mine Instagram-planer"
check(plain.presentInstagramHandoffIfNeeded(plain.draft) && plain.instagramRequest?.photo == nil && plain.instagramRequest != nil)
let first = VillageBot(id: UUID(), name: "Sam")
let second = VillageBot(id: UUID(), name: "Sam")
let other = VillageBot(id: UUID(), name: "Other")
let roster = [first, second, other, other, .init(id: VillageBot.lumiID, name:"Lumi"),
              .init(id: ChatView.mainPreferenceOwnerID, name: "FadedAI")]
for change in 0..<8 {
    MigratedAppData.shared.roster = roster
    let v = chat()
    check(v.presentInstagramHandoffIfNeeded(prompt))
    guard let request = v.instagramRequest else { exit(2) }
    var picker = v.instagramHandoff(request)
    picker.reload()
    check(picker.choices == [first, second] && picker.confirmed == nil)
    check(request.prompt == prompt && request.photo?.data == bytes)
    picker.selected = second
    check(picker.confirmed == nil)
    switch change {
    case 0: v.instagramRequest = nil // close or cancel
    case 1: v.state.draft += " ny"
    case 2: v.state.stagedPhoto = .init(data: bytes)
    case 3: v.state.sessionID = UUID()
    case 4: v.state.preferenceOwnerID = UUID()
    case 5: MigratedAppData.shared.roster = [first]
    case 6: MigratedAppData.shared.roster = [first, .init(id: second.id, name: "Renamed")]
    default: break
    }
    picker.confirm(second)
    check(picker.confirmed == (change == 7 ? second : nil))
    if change == 0 || change == 7 { check(v.draft == prompt && v.stagedPhoto?.data == bytes) }
}
print("Chat → Instagram: \(checks) Swift checks passed (local fixtures only)")
SWIFT
} | tr -d '\r' > "$tmp/check.swift"
swift "$tmp/check.swift"
