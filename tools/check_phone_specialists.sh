#!/bin/sh
# Execute production policy, persistence and catalog bridge against fake device
# capabilities. No model or iOS target is built. Run from repo root in Swift 6.
set -eu
tmp=$(mktemp -d)
trap 'rm -f "$tmp/Fixtures.swift" "$tmp/check"; rmdir "$tmp"' EXIT
cat > "$tmp/Fixtures.swift" <<'SWIFT'
import Foundation
#if SPECIALIST_PROBE
import PhoneAgentCore
#endif
enum AppStorageKeys { static let chatAutoModelRouter = "test.router" }
enum LocalCompute { static let headroom: UInt64 = 6_000 * 1_048_576 }
enum SwiftletPack {
    static let id = "swiftlet:heretic35"
    static let thoroughKey = "test.thorough35"
    static let ready = true
    static func supports(_ model: String) -> Bool { model == id || model == "swiftlet:heretic18" }
}
struct GGUFPhoneModel {
    let url: URL
    let bytes: Int64
    static func installed(id: String) -> Self? {
#if SPECIALIST_PROBE
        if let file = Inventory.files[id] {
            return Self(url: URL(fileURLWithPath: "/" + file.name), bytes: file.bytes)
        }
#endif
        if id == "fast" {
            return Self(url: URL(fileURLWithPath: "/Qwen3-4B-Instruct-2507-Q4_K_M.gguf"), bytes: 2_497_281_120)
        }
        guard id == "xxs" else { return nil }
        return Self(url: URL(fileURLWithPath: "/Qwen3.5-9B-UD-IQ3_XXS.gguf"), bytes: 4_016_235_744)
    }
}
enum GGUFPhoneRuntime {
    // Synthetic headroom only. The runtime budget has a separate test.
    static func routingMiB(for model: GGUFPhoneModel, taskMode: Bool) -> UInt64 {
        UInt64(model.bytes / 1_048_576) + 1_400
    }
}
enum PhoneModels {
    static let favoritesKey = "test.favorites"
    static let selectionKey = "test.selection"
    static func favoriteIDs(from stored: String) -> Set<String> { [] }
    static func effectiveModelID(_ selected: String) -> String { "fast" }
    static let readyVisionModelIDs = ["camera"]
    static func isReady(_ id: String) -> Bool {
#if SPECIALIST_PROBE
        return Inventory.files[id] != nil
#else
        return ["xxs","fast","camera","apple"].contains(id) || SwiftletPack.supports(id)
#endif
    }
    static func routingCapabilities(for id: String) -> [String] { id == "camera" ? ["vision"] : [] }
    static let textOptions = ["missing","fast","fast","camera","xxs"].map { (id: $0,name: $0) }
    static func minimumMemory(for id: String) -> UInt64 { 2_000 }
}
#if SPECIALIST_PROBE
struct Inventory: Decodable {
    struct File: Decodable { let name: String; let bytes: Int64 }
    static var files: [String: File] = [:]
    let models: [String: File]
    let goal: String
    let hasSharedFile: Bool?
}
@main struct Probe {
    @MainActor static func main() throws {
        while let line = readLine() {
            let input = try JSONDecoder().decode(Inventory.self, from: Data(line.utf8))
            Inventory.files = input.models
            let candidates = input.models.keys.sorted().map {
                ModelRouter.Candidate(id: $0, name: input.models[$0]!.name, location: .phone, ready: true)
            }
            let intent = AgentChatIntent.classify(input.goal, hasSharedMaterial: input.hasSharedFile == true)
            let role = PhoneSpecialistRole.dispatch(text: input.goal, agent: intent != .conversation, lookup: intent == .publicLookup)
            let pick = PhoneSpecialistRouter.select(role: role, text: input.goal, candidates: candidates,
                fallback: ModelRouter.choose(text: input.goal, candidates: candidates))
            let output = ["model": pick?.candidate.id ?? "", "role": role.rawValue, "intent": intent.rawValue]
            print(String(decoding: try JSONEncoder().encode(output), as: UTF8.self))
        }
    }
}
#else
@main struct Checks {
    @MainActor static func main() throws {
        typealias Role = PhoneSpecialistRole
        typealias Router = PhoneSpecialistRouter
        var checks = 0
        func expect(_ value: Bool, _ line: Int = #line) {
            guard value else { print("Failed on line \(line) after \(checks) checks"); exit(1) }
            checks += 1
        }
        let rows: [(String, Bool, Bool, Role)] = [
            ("Kan du hjælpe med en fødselsdagshilsen?", false,false,.chat),
            ("Læs materialet og lav to forslag", true,false,.agent),
            ("Hvordan ser det ud med de seneste priser?", true,false,.research),
            ("Find fejl i dette Swift script", true,false,.code),
            ("Kan du tjekke om beregningen passer?", true,false,.review),
            ("Sammenlign de to plakater",true,true,.vision),
            ("Omskriv ordet søg", false,false,.chat)
        ]
        for (text, agent, image, goal) in rows {
            expect(Role.infer(text: text, agent: agent, image: image) == goal)
        }
        func option(_ id: String, _ cost: UInt64, _ location: ModelRouter.Location = .phone,
                    ready: Bool = true, image: Bool = false) -> PhoneSpecialistOption {
            .init(model: .init(id: id,name: id,location: location,ready: ready,acceptsImages: image),
                  chatMiB: cost, taskMiB: cost + 1_000)
        }
        var xxs = option("xxs", 4_100)
        xxs.agentScore = 15
        var small = option("small", 2_300)
        small.chatScore = 10
        let decoys = [option("pc", 10, .pc),option("bad", 10, ready: false),option("", 0)]
        let models = decoys + [xxs,small]
        var h = PhoneSpecialistHistory()
        func choose(_ role: Role, _ available: UInt64 = 6_000, list: [PhoneSpecialistOption]? = nil) -> String? {
            PhoneSpecialistPolicy.choose(role, options: list ?? models, history: h, availableMiB: available)?.candidate.id
        }
        expect(choose(.agent) == "xxs")
        expect(choose(.chat) == "small")
        expect(choose(.agent,4_900) == "small")
        expect(choose(.vision) == nil)
        expect(choose(.vision,list: models + [option("camera",3_000,image:true)]) == "camera")
        expect(choose(.chat,list: decoys) == nil)
        h.setOverride("xxs",for: .chat)
        expect(choose(.chat) == "xxs")
        expect(choose(.chat,list: [small]) == nil)
        h.setOverride("pc",for: .chat)
        expect(choose(.chat) == nil)
        h.setOverride(nil,for: .chat)
        let event = UUID().uuidString
        h.record(role:.agent,modelID:"xxs",outcome:.verified,eventID:event)
        expect(h.stats.isEmpty)
        h.enable(true)
        h.record(role:.agent,modelID:"xxs",outcome:.failed,eventID:"this must not persist")
        expect(h.stats.isEmpty)
        for _ in 0..<4 {
            h.record(role:.agent,modelID:"xxs",outcome:.failed,eventID:UUID().uuidString)
        }
        expect(choose(.agent) == "small")
        expect(choose(.research) == "xxs")
        h.enable(false)
        expect(choose(.agent) == "xxs")
        expect(h.stats.first?.failed == 4)
        h.enable(true)
        h.record(role:.agent,modelID:"small",outcome:.verified,eventID:event)
        h.record(role:.agent,modelID:"small",outcome:.verified,eventID:event)
        h.record(role:.agent,modelID:"small",outcome:.failed,eventID:event)
        expect(h.stats.first { $0.modelID == "small" }?.verified == 1)
        h.record(role:.agent,modelID:"small",outcome:.corrected,eventID:"feedback-" + event)
        expect(h.stats.first { $0.modelID == "small" }?.corrected == 1)
        h.record(role:.agent,modelID:"small",outcome:.helpful,eventID:"feedback-" + event)
        expect(h.stats.first { $0.modelID == "small" }?.helpful == 1)
        expect(h.stats.first { $0.modelID == "small" }?.corrected == 0)
        h.retract(eventID:"feedback-" + event)
        expect(h.stats.first { $0.modelID == "small" }?.helpful == 0)
        expect(h.stats.first { $0.modelID == "small" }?.corrected == 0)
        h.setOverride("small",for:.review)
        let data = try JSONEncoder().encode(h)
        expect(!String(decoding:data,as:UTF8.self).contains("this must not persist"))
        h = try JSONDecoder().decode(PhoneSpecialistHistory.self,from:data)
        expect(h.overrideID(for:.review) == "small" && h.stats.count == 2)
        h.forget("small",includingOverride:true)
        expect(h.overrideID(for:.review) == nil && h.stats.count == 1)
        for _ in 0..<300 {
            h.record(role:.agent,modelID:"xxs",outcome:.toolFailure,eventID:UUID().uuidString)
        }
        expect(h.stats.first?.toolFailure == 256 && h.stats.first?.adjustment == 0)
        h.resetLearning()
        expect(h.stats.isEmpty)
        expect(Router.candidates(for:.vision).map(\.id) == ["camera"])
        expect(Router.candidates(for:.chat).count == 3)
        let pair = ["xxs", "apple"].map { ModelRouter.Candidate(id: $0, name: $0, location: .phone, ready: true) }
        expect(Router.partner(for:"xxs", role:.agent, candidates:pair) == "apple")
        expect(Router.partner(for:"apple", role:.agent, candidates:pair) == "xxs")
        expect(Router.partner(for:"apple", role:.vision, candidates:pair) == nil)
        expect(Router.partner(for:"xxs", role:.agent, candidates:Array(pair.prefix(1))) == nil)
        let moe = [SwiftletPack.id, "swiftlet:heretic18"].map {
            ModelRouter.Candidate(id: $0, name: $0, location: .phone, ready: true)
        }
        func autoPack(conserve: Bool = false, thorough: Bool = true) -> String? {
            Router.select(role:.agent, text:"Opgave", candidates:moe, fallback:nil,
                          conserve:conserve, thorough:thorough)?.candidate.id
        }
        expect(autoPack() == nil)
        UserDefaults.standard.set(true, forKey: SwiftletPack.thoroughKey)
        expect(autoPack() == SwiftletPack.id)
        expect(autoPack(conserve:true) == nil)
        expect(autoPack(thorough:false) == nil)
        UserDefaults.standard.removeObject(forKey: SwiftletPack.thoroughKey)
        expect(Router.recommendations()[.agent]?.candidate.id == "xxs")
        expect(Router.recommendations()[.chat]?.candidate.id == "fast")
        expect(Router.testSummary(for: "xxs")?.contains("24/36") == true)
        expect(Router.testSummary(for: "fast")?.contains("13/18") == true)
        expect(Router.testSummary(for: GGUFPhoneModel(url:URL(fileURLWithPath:"/Qwen3.5-9B-UD-IQ3_XXS.gguf"),bytes:1)) == nil)
        expect(Router.recommendations()[.vision]?.candidate.id == "camera")
        Router.setOverride("fast",for:.agent)
        let override = Router.select(role:.agent,text:"",candidates:Router.candidates(for:.agent),fallback:nil)
        expect(override?.candidate.id == "fast" && Router.automatic(for:.agent)?.candidate.id == "xxs")
        Router.setOverride("missing",for:.agent)
        expect(Router.overrideID(for:.agent) == "fast")
        Router.learningEnabled = true
        Router.record(role:.agent,modelID:"fast",outcome:.verified,eventID:event)
        expect(Router.stats.first?.verified == 1)
        Router.forget(modelID:"fast")
        expect(Router.stats.isEmpty && Router.overrideID(for:.agent) == "fast")
        Router.forgetModel("fast")
        expect(Router.overrideID(for:.agent) == nil)
        expect(Role.dispatch(text:"Vejret?",agent:true,lookup:true) == .research)
        print("Phone specialist checks passed: \(checks)")
    }
}
#endif
SWIFT
if [ -n "${SWIFT_ROLE_MODULE:-}" ]; then
    dir="$SWIFT_ROLE_MODULE"
    swiftc -swift-version 5 -parse-as-library -D SPECIALIST_PROBE -I "$dir/Modules" \
        -I .build/agent-vendors/GRDB.swift/Sources/GRDBSQLite \
        App/ModelRouter.swift App/PhoneSpecialistRouter.swift "$tmp/Fixtures.swift" \
        "$dir"/PhoneAgentCore.build/*.swift.o "$dir"/GRDB.build/*.swift.o -lsqlite3 -o "$tmp/check"
    HOME="$tmp" "$tmp/check"
    exit 0
fi
swiftc -swift-version 5 -parse-as-library App/ModelRouter.swift App/PhoneSpecialistRouter.swift "$tmp/Fixtures.swift" -o "$tmp/check"
HOME="$tmp" "$tmp/check"
