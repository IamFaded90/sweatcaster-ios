#if LAB_ROUTER_PROBE
import Foundation
import PhoneAgentCore

// Each line exchanged with the local runner is base64 UTF-8. Never opens a real account.
@main @MainActor struct LabRouterProbe {
    static func main() async throws {
        let tool = LabMCPTool(["name":"parcel_status","description":"Find shipment by parcel code",
            "annotations":["readOnlyHint":true],"inputSchema":["type":"object","required":["code"],
            "properties":["code":["type":"string"]]]])!
        let entries = [
            LabCatalogEntry(account:UUID(),title:"event_list",subtitle:"Kalender",detail:"Find appointments",tool:nil),
            LabCatalogEntry(account:UUID(),title:tool.name,subtitle:"Pakker",detail:"Find shipment by parcel code",tool:tool),
            LabCatalogEntry(account:UUID(),title:"stock_read",subtitle:"Lager",detail:"Read inventory by product ID",tool:nil)]
        let ask:LabCatalogRouter.Generate = { prompt in
            print("INPUT " + Data(prompt.utf8).base64EncodedString())
            fflush(stdout)
            guard let line = readLine(), let bytes = Data(base64Encoded:line) else { throw DirectError.invalid }
            return String(decoding:bytes,as:UTF8.self)
        }
        var correct = 0
        let parcel = "Er forsendelsen med nummer ZX-2481 nået frem?"
        for (request,expected) in [(parcel,"parcel_status"),("Hvad har jeg af aftaler på torsdag?","event_list"),("Godmorgen, fortæl en vittighed.",""),("Hvor mange stk. af vare PR-97 er der tilbage på hylden?","stock_read")] {
            let actual = try await LabCatalogRouter.choose(entries,goal:request,generate:ask)?.map(\.title).joined(separator:",") ?? "invalid"
            print("RESULT \(expected) -> \(actual)")
            if expected == actual { correct += 1 }
        }
        let draft = try? await LabCatalogRouter.draft(tool,goal:parcel,generate:ask)
        if draft == #"{"code":"ZX-2481"}"# { correct += 1 }
        print("RESULT arguments \(draft ?? "invalid")")
        print("SCORE \(correct)/5")
        var extra = 0
        let shuffled = Array(entries.reversed())
        for (request,expected) in [("Kan du skrive en fødselsdagshilsen til min søster?",""),
            ("Tjek, om jeg skal til noget fredag formiddag.","event_list"),
            ("Slå restbeholdningen for varenummer K508 op.","stock_read"),
            ("Hvor langt er min pakke P-221 kommet?","parcel_status"),
            ("Hvordan forbereder man sig generelt til et jobinterview?","")] {
            let actual = try await LabCatalogRouter.choose(shuffled,goal:request,generate:ask)?.map(\.title).joined(separator:",") ?? "invalid"
            print("EXTRA \(expected) -> \(actual)")
            if expected == actual { extra += 1 }
        }
        print("EXTRA SCORE \(extra)/5")
        #if LAB_SERVICE_TESTS
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let lab = try LabSession(root:root)
        let host = "https://exhibit.example.org"
        var calls = [String]()
        LabServices.mock = { request in
            guard let url = request.url, url.host == "exhibit.example.org", request.httpMethod == "GET" else { throw DirectError.rejected }
            if url.path == "/api.json" {
                let path:[String:Any] = ["name":"code","in":"path","schema":["type":"string"]]
                let get:[String:Any] = ["operationId":"exhibit_find","description":"Find placering af en udstilling via kode","parameters":[path]]
                return ["openapi":"3.1.0","paths":["/exhibits/{code}":["get":get]]]
            }
            calls.append(url.path)
            guard url.path == "/exhibits/PK-805" else { throw DirectError.rejected }
            return ["placering":"Ravnsalen","kode":"PK-805"]
        }
        let account = try await LabServices.openAPI(host+"/api.json",key:"",apiKey:false)
        try LabServices.install(account,owner:lab.owner)
        defer { try? LabServices.purge(owner:lab.owner) }
        let goal = "I hvilken sal kan jeg finde udstillingen med koden PK-805?"
        let options = LabCatalogRouter.ranked(entries + LabCatalogStore.suggestions(owner:lab.owner,goal:goal),goal:goal)
        guard let choice = try await LabCatalogRouter.choose(options,goal:goal,generate:ask)?.first,
              choice.account == account.id, let selected = choice.tool,
              let arguments = try? await LabCatalogRouter.draft(selected,goal:goal,generate:ask),
              arguments == #"{"code":"PK-805"}"#, calls.isEmpty else {
            print("TASK FAIL: selection or arguments")
            return
        }
        let grant = LabServiceGrant(owner:lab.owner,row:account,tool:selected,arguments:arguments)
        let task = try lab.start(goal,model:"xxs",source:nil,prior:nil,revising:false)
        let result = try await lab.run(task,model:{ prompt,rules in
            let pair = try JSONEncoder().encode([rules,prompt])
            return try await ask(String(decoding:pair,as:UTF8.self))
        },connection:grant,onChange:{_ in})
        let pass = result.state == .completed && result.answer.contains("Ravnsalen") &&
            result.receipts.contains(where: { $0.verified && $0.output.contains("Ravnsalen") }) && calls == ["/exhibits/PK-805"]
        print("TASK \(pass ? "PASS":"FAIL") \(result.state) \(result.message) \(result.answer) \(calls)")
        #endif
    }
}
#endif
