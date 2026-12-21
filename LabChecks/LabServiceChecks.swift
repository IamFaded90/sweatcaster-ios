#if LAB_SERVICE_TESTS
import Foundation
import PhoneAgentCore
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

@main @MainActor struct LabServiceChecks {
    static func denied(_ body:() async throws -> Void) async {
        do { try await body(); fatalError("Expected denial") } catch { }
    }

    static func loop(_ owner:UUID, _ grant:LabServiceGrant, goal:String, expected:String) async throws {
        let store = try AgentTaskStore(path:":memory:")
        let task = AgentRecord(owner:owner,goal:goal,model:"fixture")
        try store.save(task)
        let access = try LabServices.access(for:task,grant:grant)!
        let name = access.specs.first!.name
        var id:UUID?
        let result = try await PhoneAgentLoop(store:store).run(task.id,tools:access.specs,
            model:{ _,_ in
                if let id { return #"{"finish":"\#(expected)","evidence":["\#(id.uuidString)"]}"# }
                return #"{"tool":"\#(name)","input":"{}"}"#
            }, review:{ prompt,_ in
                guard prompt.contains(expected), id != nil else { throw DirectError.rejected }
                return #"{"pass":true,"issue":""}"#
            }, execute:{ call, record in
                let receipt = try await access.perform(call,record:record)
                guard receipt.output.contains(expected) else { throw DirectError.rejected }
                id = receipt.id
                return receipt
            },useMemory:false,requiredReads:[name],planning:true,compactProfile:true)
        precondition(result.state == .completed && result.answer.contains(expected) && id != nil,
                     "\(name) \(result.state) \(result.message) \(result.receipts) \(result.calls)")
    }

    static func checkOtherServices(_ owner:UUID, _ tool:LabMCPTool, _ shape:[String:Any]) async throws {
        var saw = [String]()
        LabMCP.mock = { request in
            let body = try JSONSerialization.jsonObject(with:request.httpBody!) as! [String:Any]
            let method = body["method"] as! String
            precondition(request.value(forHTTPHeaderField:"x-api-key") == "key")
            var headers = ["Content-Type":"application/json"]
            var status = 200
            saw.append(method)
            var result = [String:Any]()
            if method == "initialize" {
                headers["Mcp-Session-Id"] = "mock-id"
                result["protocolVersion"] = "2025-06-18"
            } else {
                precondition(request.value(forHTTPHeaderField:"Mcp-Session-Id") == "mock-id")
                precondition(request.value(forHTTPHeaderField:"MCP-Protocol-Version") == "2025-06-18")
                switch method {
                case "notifications/initialized": status = 202
                case "tools/list": result["tools"] = [shape]
                case "tools/call":
                    let params = body["params"] as! [String:Any]
                    precondition(params["name"] as? String == "search")
                    precondition(params["arguments"] as? [String:String] == ["q":"bog"])
                    result["content"] = [["type":"text","text":"Havblik"]]
                    headers["Content-Type"] = "text/event-stream"
                default: fatalError("Unexpected method")
                }
            }
            let packet:[String:Any] = ["jsonrpc":"2.0","id":body["id"] as? Int ?? 0,"result":result]
            var data = try JSONSerialization.data(withJSONObject:packet)
            if method == "tools/call" { data = Data("data: ".utf8) + data + Data("\r\n\r\n".utf8) }
            return (data, HTTPURLResponse(url:request.url!,statusCode:status,httpVersion:nil,headerFields:headers)!)
        }
        let row = try await LabServices.mcp("https://server.example.org/mcp",key:"key",apiKey:true)
        try LabServices.install(row,owner:owner)
        let status = try await LabServices.checkIdentity(owner:owner,id:row.id)
        let listing = ["initialize","notifications/initialized","tools/list"]
        precondition(status.contains("Værktøjsliste") && saw == listing + listing)
        let grant = LabServiceGrant(owner:owner,row:row,tool:tool,arguments:#"{"q":"bog"}"#)
        try await loop(owner,grant,goal:"Find bogens titel på min MCP-server",expected:"Havblik")
        precondition(saw.filter { $0 == "tools/call" }.count == 1)
        print("PASS PhoneAgentLoop MCP negotiation, fixed argument, SSE receipt")

        var files = 0
        LabServices.mock = { request in
            if request.url?.path == "/api/v3/connected_accounts" {
                return ["items":[["id":"ca_drive","user_id":"test","toolkit":["slug":"google_drive"],"status":"ACTIVE"]]]
            }
            files += 1
            let body = try JSONDecoder().decode([String:String].self,from:request.httpBody!)
            precondition(body["endpoint"]?.hasPrefix("https://www.googleapis.com/drive/v3/files?") == true)
            return ["status":200,"data":["files":[["name":"Rejseplan"]]]]
        }
        let drive = try await LabServices.composio(.googledrive,user:"test",account:"ca_drive",key:"key")
        try LabServices.install(drive,owner:owner)
        let driveStatus = try await LabServices.checkIdentity(owner:owner,id:drive.id)
        precondition(driveStatus.contains("Composio") && files == 0)
        try await loop(owner,LabServiceGrant(owner:owner,row:drive),goal:"Vis mig den seneste fil på mit Google Drive",expected:"Rejseplan")
        precondition(files == 1)
        print("PASS PhoneAgentLoop Composio and Google Drive fixture")
    }

    static func checkIdentityOnly() async throws {
        let owner = UUID(), other = UUID()
        defer { try? LabServices.purge(owner:owner); LabServices.mock = nil }
        let address = "private@example.org"
        let secret = "local-fixture-key"
        let token = LabServiceToken(access:secret,refresh:nil,expires:.distantFuture)
        for service in DirectRead.allCases {
            var requests = 0
            LabServices.mock = { request in
                requests += 1
                precondition(request.httpMethod == "GET" && request.value(forHTTPHeaderField:"Authorization") == "Bearer " + secret)
                switch request.url?.absoluteString {
                case "https://graph.microsoft.com/v1.0/me?$select=id,userPrincipalName":
                    precondition(service.microsoft)
                    return ["id":"external","userPrincipalName":address]
                case "https://openidconnect.googleapis.com/v1/userinfo":
                    precondition(!service.microsoft)
                    return ["sub":"external","email":address]
                case "https://gmail.googleapis.com/gmail/v1/users/me/profile?fields=emailAddress":
                    precondition(service == .gmail)
                    return ["emailAddress":address]
                default: fatalError("Login and connection checks cannot request content")
                }
            }
            let row = try await LabServiceOAuth.account(service,client:"test",token:token)
            try LabServices.install(row,owner:owner)
            let before = requests
            _ = try LabServices.accounts(owner)
            await denied { _ = try await LabServices.checkIdentity(owner:other,id:row.id) }
            precondition(requests == before)
            let status = try await LabServices.checkIdentity(owner:owner,id:row.id)
            precondition(!status.contains(address) && !status.contains(secret) && !status.contains("external"))
            precondition(status.contains(service == .gmail ? "Ingen mails" : "ikke testet"))
            precondition(requests == (service == .gmail ? 4 : 2))
        }
        print("PASS direct sign-in and checks use only identity or Gmail profile for all \(DirectRead.allCases.count) services")

        let expired = LabServiceToken(access:secret,refresh:"refresh",expires:.distantPast)
        let outlook = LabServiceAccount(mode:.direct,service:.outlook,label:address,token:expired,client:"test",subject:"external")
        try LabServices.install(outlook,owner:owner)
        var changed = false, calls = 0
        LabServices.mock = { request in
            calls += 1
            if request.url?.path == "/common/oauth2/v2.0/token" {
                precondition(request.httpMethod == "POST")
                return ["access_token":"replacement","refresh_token":"rotated","expires_in":3600]
            }
            precondition(request.url?.path == "/v1.0/me" && request.value(forHTTPHeaderField:"Authorization") == "Bearer replacement")
            return ["id":changed ? "different" : "external","userPrincipalName":address]
        }
        _ = try await LabServices.checkIdentity(owner:owner,id:outlook.id)
        let saved = try LabServices.current(owner,outlook.id)
        precondition(calls == 2 && saved.token.refresh == "rotated")
        changed = true
        await denied { _ = try await LabServices.checkIdentity(owner:owner,id:outlook.id) }
        LabServices.mock = { _ in throw URLError(.notConnectedToInternet) }
        do {
            _ = try await LabServices.checkIdentity(owner:owner,id:outlook.id)
            fatalError("Offline identity cannot be confirmed")
        } catch DirectError.offline {}
        let stale = try LabServices.current(owner,outlook.id)
        precondition(stale.checked == saved.checked)
        var swapped = stale
        swapped.token = token
        LabServices.mock = { _ in
            try LabServices.install(swapped,owner:owner)
            return ["id":"external","userPrincipalName":address]
        }
        await denied { _ = try await LabServices.checkIdentity(owner:owner,id:outlook.id) }
        let surviving = try LabServices.current(owner,outlook.id)
        precondition(surviving == swapped)
        LabServices.mock = { _ in
            try LabServices.disconnect(owner:owner,id:outlook.id)
            return ["id":"external","userPrincipalName":address]
        }
        await denied { _ = try await LabServices.checkIdentity(owner:owner,id:outlook.id) }
        await denied { _ = try LabServices.current(owner,outlook.id) }
        print("PASS identity refresh, account mismatch, offline, cancellation by disconnect without restoring a key")

        let row = LabServiceAccount(mode:.composio,service:.outlook,label:"fake",token:token,client:"user",subject:"ca_own")
        try LabServices.install(row,owner:owner)
        let active:[String:Any] = ["id":"ca_own","user_id":"user","toolkit":["slug":"outlook"],"status":"ACTIVE"]
        let invalid:[[String:Any]] = [["user_id":"other"],["id":"ca_other"],["toolkit":["slug":"gmail"]],
            ["toolkit":["slug":"out_look"]],["status":"REVOKED"],["is_disabled":true],
            ["auth_config":["is_disabled":true]],["auth_config":["status":"DISABLED"]],["account_type":"SHARED"]]
        for change in invalid {
            LabServices.mock = { request in
                precondition(request.url?.path == "/api/v3/connected_accounts" && request.httpMethod == "GET")
                return ["items":[active.merging(change) { _,value in value }]]
            }
            await denied { _ = try await LabServices.checkIdentity(owner:owner,id:row.id) }
            await denied { _ = try await LabServices.composio(.outlook,user:"user",account:row.subject,key:secret) }
        }
        print("PASS Composio rejects another owner, account, toolkit, revoked, disabled and shared connections")
    }

    static func checkCatalog() async throws {
        let owner = UUID(), other = UUID()
        defer { try? LabServices.purge(owner:owner) }
        let api = "https://books.example.org/openapi.json"
        let payload = Data(#"{"version":1,"services":[{"name":"Bog","kind":"openapi","url":"https://books.example.org/openapi.json"}]}"#.utf8)
        let pack = try LabCatalogPackage.parse(payload)
        let added = try LabCatalogStore.merge(pack,owner:owner)
        let duplicate = try LabCatalogStore.merge(pack,owner:owner)
        precondition(added == 1 && duplicate == 0 && LabCatalogStore.pending(other).isEmpty)
        precondition(!LabCatalogStore.hasEntries(owner:owner))
        for bad in [api + "?key=secret",api + "/secret",api + "/123456789012345678901234","https://u:pw@books.example.org/openapi.json","http://books.example.org/openapi.json","https://localhost/openapi.json"] {
            let wrong = LabCatalogPackage(services:[.init(name:"Bog",kind:.openapi,url:bad)])
            await denied { _ = try LabCatalogStore.merge(wrong,owner:owner) }
        }
        let keys = Data(#"{"version":1,"services":[{"name":"Bog","kind":"openapi","url":"https://books.example.org/openapi.json","token":"leak"}]}"#.utf8)
        await denied { _ = try LabCatalogPackage.parse(keys) }
        try LabCatalogStore.remove(pack.services[0],owner:owner)
        precondition(LabCatalogStore.pending(owner).isEmpty)
        let again = try LabCatalogStore.merge(pack,owner:owner)
        precondition(again == 1)
        try LabServices.purge(owner:owner)
        precondition(LabCatalogStore.pending(owner).isEmpty)
        print("PASS transfer without credentials, inactive import, duplicates, URL validation, account isolation and deletion")

        var catalogVersion = "1"
        var reads = 0
        let pathParameter:[String:Any] = ["name":"book","in":"path","schema":["type":"string","minLength":1]]
        let queryParameter:[String:Any] = ["name":"q","in":"query","schema":["type":"string","maxLength":20]]
        let limit:[String:Any] = ["name":"limit","in":"query","schema":["type":"integer","minimum":1,"maximum":3]]
        let stock:[String:Any] = ["name":"stock","in":"query","schema":["type":"boolean"]]
        let locale:[String:Any] = ["name":"locale","in":"query","schema":["type":"string","enum":["da","en"]]]
        func apiData(_ base:String) -> [String:Any] {
            let op:[String:Any] = ["operationId":"findBook","summary":"Opslag i bøger " + catalogVersion,"parameters":[pathParameter,queryParameter,limit,stock,locale]]
            let paths:[String:Any] = ["/books/{book}":["get":op],"/delete":["get":["operationId":"deleteRecord"]],
                                     "/new":["post":["operationId":"postBook"]],"/drop":["get":["operationId":"getBooks"]]]
            return ["openapi":"3.1.0","servers":[["url":base]],"paths":paths]
        }
        await denied { _ = try LabCatalogTransport.parseAPI(apiData("https://other.example.org"),url:URL(string:api)!) }
        await denied { _ = try LabCatalogTransport.parseAPI(apiData("/delete/"),url:URL(string:api)!) }
        let definitions:[String:Any] = [
            "parameters":["Book":["name":"book","in":"path","schema":["$ref":"#/components/schemas/Code"]],
                          "External":["$ref":"https://other.example.org/parameter"],
                          "Loop":["$ref":"#/components/parameters/Loop"]],
            "schemas":["Code":["type":"string","maxLength":5]]
        ]
        let linkedPaths = Dictionary(uniqueKeysWithValues:["Book","External","Loop"].map { key in
            let operation:[String:Any] = ["operationId":"lookup"+key,"parameters":[["$ref":"#/components/parameters/"+key]]]
            return ("/"+key+"/{book}",["get":operation])
        })
        let linked:[String:Any] = ["openapi":"3.1.0","servers":[["url":"/v1/"]],"paths":linkedPaths,"components":definitions]
        let available = try LabCatalogTransport.parseAPI(linked,url:URL(string:api)!)
        precondition(available.count == 1 && available[0].route == .get("/v1/Book/{book}"))
        precondition(available[0].accepts(#"{"book":"DK21"}"#) && !available[0].accepts(#"{"book":"toolong"}"#))
        print("PASS OpenAPI local components, safe base path and no external or cyclic parameter lookup")
        LabServices.mock = { request in
            precondition(request.value(forHTTPHeaderField:"Authorization") == "Bearer LABNOTREAL")
            precondition(request.httpMethod == "GET")
            if request.url?.absoluteString == api { return apiData("/v1") }
            precondition(request.url?.absoluteString == "https://books.example.org/v1/books/DK21?limit=2&q=hav%20%26%20bog&stock=false")
            reads += 1
            return ["title":"Havblik"]
        }
        let row = try await LabServices.openAPI(api,key:"LABNOTREAL",apiKey:false)
        guard let tool = row.tools.first, row.tools.count == 1 else { fatalError("Missing or unsafe operation") }
        for bad in [#"{"book":"X","stock":1}"#,#"{"book":"X","limit":true}"#,#"{"book":"X","limit":0}"#,
                    #"{"book":"X","limit":4}"#,#"{"book":"X","locale":"es"}"#,#"{"book":"","limit":1}"#] {
            precondition(!tool.accepts(bad))
        }
        await denied { _ = try LabCatalogTransport.getURL(row,path:"/v1/{book}",arguments:["book":"../other"]) }
        try LabServices.install(row,owner:owner)
        let export = try JSONEncoder().encode(LabCatalogStore.exports(owner:owner))
        precondition(!String(decoding:export,as:UTF8.self).contains("LABNOTREAL"))
        let goal = "Find titlen på bog DK21"
        let entries = LabCatalogStore.suggestions(owner:owner,goal:goal)
        let selected = try await LabCatalogRouter.choose(entries,goal:goal) { prompt in
            precondition(!prompt.contains("LABNOTREAL") && prompt.contains("findBook") && !prompt.contains(api))
            return #"{"subject":"Bog","name":"findBook","id":"T0"}"#
        }
        let none = try await LabCatalogRouter.choose(entries,goal:goal) { _ in #"{"subject":"Hej","name":"NONE","id":"NONE"}"# }
        let decline = try await LabCatalogRouter.choose(entries,goal:goal) { _ in "none, T0 is unnecessary" }
        let conflict = try await LabCatalogRouter.choose(entries,goal:goal) { _ in #"{"subject":"Bog","name":"other","id":"T0"}"# }
        let unknown = try await LabCatalogRouter.choose(entries,goal:goal) { _ in "T01" }
        let ambiguous = try await LabCatalogRouter.choose(entries+entries,goal:goal) { _ in "T0,T1" }
        precondition(selected?.first?.tool == tool && none?.isEmpty == true && unknown == nil && ambiguous == nil)
        precondition(decline?.first == nil && conflict?.first == nil)
        let args = tool.arguments(["book":"DK21","q":"hav & bog","limit":"2","stock":"false"])!
        let draft = try await LabCatalogRouter.draft(tool,goal:goal) { _ in args }
        precondition(draft == args)
        await denied { _ = try await LabCatalogRouter.draft(tool,goal:goal) { _ in #"{"book":"DK21","hidden":true}"# } }
        let stale = LabServiceGrant(owner:owner,row:row,tool:tool,arguments:args)
        try await loop(owner,LabServiceGrant(owner:owner,row:row,tool:tool,arguments:args),goal:goal,expected:"Havblik")
        precondition(reads == 1)
        catalogVersion = "2"
        await denied { _ = try await LabCatalogTransport.call(row,tool:tool,arguments:args) {} }
        _ = try await LabServices.checkIdentity(owner:owner,id:row.id)
        await denied { _ = try LabServices.access(for:AgentRecord(owner:owner,goal:goal,model:"fixture"),grant:stale) }
        precondition(reads == 1)
        print("PASS isolated model selector, NONE precedence, bounded argument forms, OpenAPI receipt in PhoneAgentLoop, changed catalog blocked")

        var apiCalls = 0
        let user = "lab-fixture"
        LabServices.mock = { request in
            precondition(request.value(forHTTPHeaderField:"x-api-key") == "test-key")
            switch request.url?.path {
            case "/api/v3/connected_accounts":
                return ["items":[["id":"ca_demo","user_id":user,"toolkit":["slug":"github"],"status":"ACTIVE"]]]
            case "/api/v3/tools":
                let good:[String:Any] = ["slug":"GITHUB_LIST_REPOSITORIES","toolkit":["slug":"github"],"version":"20250101_01",
                                         "tags":["readOnlyHint"],"input_parameters":["type":"object","properties":[String:String]()]]
                var bad = good
                bad["slug"] = "GITHUB_READ_AND_WRITE"
                bad["tags"] = ["readOnlyHint","updateHint"]
                return ["items":[good,bad]]
            case "/api/v3/tools/execute/GITHUB_LIST_REPOSITORIES":
                let payload = try JSONSerialization.jsonObject(with:request.httpBody!) as! [String:Any]
                precondition(payload["connected_account_id"] as? String == "ca_demo" && payload["user_id"] as? String == user &&
                             payload["version"] as? String == "20250101_01")
                apiCalls += 1
                return ["successful":true,"data":["repository":"Havblik"]]
            default: fatalError("Wrong service")
            }
        }
        let remote = try await LabServices.privateAccounts(user:user,key:"test-key").first!
        let connected = try await LabServices.dynamic(remote,user:user,key:"test-key")
        precondition(connected.tools.count == 1 && connected.tools[0].name == "GITHUB_LIST_REPOSITORIES")
        try LabServices.install(connected,owner:owner)
        _ = try await LabServices.checkIdentity(owner:owner,id:connected.id)
        precondition(apiCalls == 0)
        let grant = LabServiceGrant(owner:owner,row:connected,tool:connected.tools[0])
        try await loop(owner,grant,goal:"Find mit seneste projekt på GitHub",expected:"Havblik")
        precondition(apiCalls == 1)
        print("PASS Composio dynamic account, read tag, exact user, provider version and single execution")
        try await checkMultiple(owner,connected)
    }

    static func checkMultiple(_ owner:UUID,_ row:LabServiceAccount) async throws {
        let api = "https://books.example.org/catalog"
        var calls = [String](), failSecond = false, cancelSecond = false
        LabServices.mock = { request in
            if request.url?.absoluteString == api {
                let path:[String:Any] = ["name":"n","in":"path","schema":["type":"string"]]
                let get:[String:Any] = ["operationId":"lookup","parameters":[path]]
                return ["openapi":"3.1.0","paths":["/books/{n}":["get":get]]]
            }
            guard let key = request.url?.lastPathComponent else { throw DirectError.rejected }
            calls.append(key)
            if cancelSecond && key == "B" { throw CancellationError() }
            if failSecond && key == "B" { throw DirectError.offline }
            return ["title":"Havblik " + key]
        }
        let apiRow = try await LabServices.openAPI(api,key:"",apiKey:false)
        try LabServices.install(apiRow,owner:owner)
        func read(_ key:String) -> LabServiceGrant {
            LabServiceGrant(owner:owner,row:apiRow,tool:apiRow.tools.first,arguments:#"{"n":"\#(key)"}"#)
        }
        let a = read("A"), b = read("B"), c = read("C")
        let bundle = try a.appending(b).appending(c)
        precondition(bundle.count == 3 && bundle.hasDynamicReads)
        await denied { _ = try bundle.appending(read("D")) }
        await denied { _ = try a.appending(read("A")) }
        await denied { _ = try a.appending(LabServiceGrant(owner:UUID(),row:apiRow,tool:apiRow.tools.first)) }
        await denied { _ = try a.appending(LabServiceGrant(owner:owner,row:row)) }
        let run = AgentRecord(owner:owner,goal:"Vis titlerne på de tre bøger",model:"fixture")
        let store = try AgentTaskStore(path:":memory:")
        try store.save(run)
        let access = try LabServices.access(for:run,grant:bundle)!
        await denied { _ = try LabServices.access(for:run,grant:a) }
        var evidence = [String]()
        let result = try await PhoneAgentLoop(store:store).run(run.id,tools:access.specs,
            model:{ _,_ in
                if evidence.count == 3 {
                    return #"{"finish":"Havblik A, Havblik B og Havblik C","evidence":["\#(evidence.joined(separator:"\",\""))"]}"#
                }
                let name = access.specs[evidence.count].name
                return #"{"tool":"\#(name)","input":"{}"}"#
            },review:{ _,_ in #"{"pass":true,"issue":""}"# },execute:{ call, record in
                let receipt = try await access.perform(call,record:record)
                evidence.append(receipt.id.uuidString)
                return receipt
            },useMemory:false,requiredReads:access.requiredReads,planning:true,compactProfile:true)
        precondition(result.state == .completed && calls == ["A","B","C"] && evidence.count == 3,"\(result.message) \(calls)")
        calls = []; failSecond = true
        let next = try read("A").appending(read("B")).appending(read("C"))
        let partial = try LabServices.access(for:run,grant:next)!
        func perform(_ index:Int) async throws {
            _ = try await partial.perform(.init(tool:partial.specs[index].name,input:"{}"),record:run)
        }
        try await perform(0)
        await denied { try await perform(1) }
        await denied { try await perform(0) }
        await denied { try await perform(2) }
        precondition(calls == ["A","B"])
        print("PASS three individually pinned reads in PhoneAgentLoop, no replay, abort after failure, duplicate/owner/limit guards")
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let session = try LabSession(root:root)
        let bot = session.owner
        try LabServices.install(apiRow,owner:bot)
        defer { try? LabServices.purge(owner:bot) }
        func step(_ key:String) -> LabServiceGrant {
            LabServiceGrant(owner:bot,row:apiRow,tool:apiRow.tools.first,arguments:#"{"n":"\#(key)"}"#)
        }
        let first = try step("A").appending(step("B")).appending(step("C"))
        var saved = try session.start(run.goal,model:"fixture",source:nil,prior:nil,revising:false)
        let checkpoint = try LabReadCheckpoint(record:saved,grant:first)
        try session.rememberReads(checkpoint)
        let original = try LabServices.access(for:saved,grant:first)!
        calls = []
        let hit = try await original.perform(.init(tool:"catalog_read_1",input:"{}"),record:saved)
        saved.receipts.append(hit)
        saved.state = .paused
        try session.store.save(saved)
        let reopened = try LabSession(root:root)
        let task = try reopened.store.load(saved.id,owner:bot)
        let resume = try reopened.checkpoint(task)!
        precondition(resume == checkpoint && resume.missing(task).map(\.alias) == ["catalog_read_2","catalog_read_3"])
        await denied { _ = try LabServices.access(for:task,grant:step("B"),restoring:resume) }
        await denied { _ = try await reopened.run(task,model:{ _,_ in fatalError() },onChange:{_ in}) }
        failSecond = false
        let reapproved = try resume.renew(task)
        let approved = try LabServices.access(for:task,grant:reapproved,restoring:resume)!
        await denied { _ = try await approved.perform(.init(tool:"catalog_read_1",input:"{}"),record:task) }
        let afterReopen = try resume.renew(task)
        var sent = 1
        let done = try await reopened.run(task,model:{ _,_ in
            let current = try reopened.store.load(task.id,owner:bot)
            let hits = current.receipts.filter(\.verified).map { $0.id.uuidString }
            if hits.count == 3 {
                return #"{"finish":"Havblik A, Havblik B og Havblik C","evidence":["\#(hits.joined(separator:"\",\""))"]}"#
            }
            sent += 1
            return #"{"tool":"catalog_read_\#(sent)","input":"{}"}"#
        },review:{_,_ in #"{"pass":true,"issue":""}"# },connection:afterReopen,onChange:{_ in})
        precondition(done.id == task.id && done.state == .completed,done.message)
        precondition(calls == ["A","B","C"])
        try reopened.delete(task.id)
        precondition(!FileManager.default.fileExists(atPath:root.appendingPathComponent(task.id.uuidString).path))
        print("PASS • persisted reads, new approval after reopening, no duplicate call, no access carried over, deletion")

        // Stop *inside* the second call, not between calls. The journal must
        // remember the uncertain, non-replayable request until explicit renewal.
        calls = []; cancelSecond = true
        let started = try reopened.start(run.goal,model:"fixture",source:nil,prior:nil,revising:false)
        let staged = try step("A").appending(step("B")).appending(step("C"))
        let stopped = try await reopened.run(started,model:{ _,_ in
            fatalError("Do not ask the model to reconstruct approved inputs")
        },connection:staged,onChange:{_ in})
        precondition(stopped.state == .paused && calls == ["A","B"])
        let restarted = try LabSession(root:root)
        let interrupted = try restarted.store.load(started.id,owner:bot)
        let interruptedPlan = try restarted.checkpoint(interrupted)!
        precondition(interruptedPlan.missing(interrupted).map(\.alias) == ["catalog_read_2","catalog_read_3"])
        cancelSecond = false
        await denied { _ = try await restarted.run(interrupted,model:{ _,_ in fatalError() },onChange:{_ in}) }
        await denied { _ = try await restarted.run(interrupted,model:{ _,_ in fatalError() },connection:staged,onChange:{_ in}) }
        await denied {
            let fresh = try interruptedPlan.renew(interrupted)
            _ = try await restarted.run(started,model:{ _,_ in fatalError() },connection:fresh,onChange:{_ in})
        }
        precondition(calls == ["A","B"])
        let renewed = try interruptedPlan.renew(interrupted)
        let recovered = try await restarted.run(interrupted,model:{ _,_ in
            let current = try restarted.store.load(started.id,owner:bot)
            let hits = current.receipts.filter(\.verified).map { $0.id.uuidString }
            precondition(hits.count == 3)
            return #"{"finish":"Havblik A, Havblik B og Havblik C","evidence":["\#(hits.joined(separator:"\",\""))"]}"#
        },review:{_,_ in #"{"pass":true,"issue":""}"# },connection:renewed,onChange:{_ in})
        precondition(recovered.id == started.id && recovered.state == .completed,recovered.message)
        precondition(calls == ["A","B","B","C"] && recovered.receipts.filter(\.verified).count == 3)
        try restarted.delete(recovered.id)
        print("PASS cancellation during B, stale snapshot and spent permission blocked, new approval retries only B then C")

        let replacement = try await LabServices.openAPI(api,key:"other",apiKey:false)
        precondition(replacement.id != apiRow.id)
        try LabServices.install(replacement,owner:bot)
        await denied { _ = try interruptedPlan.renew(interrupted) }
        precondition(calls == ["A","B","B","C"])
        print("PASS identical public endpoint under a replacement account cannot renew the old read plan")
    }

    static func main() async throws {
        let alice = UUID(), bob = UUID()
        let redirect = URL(string:"fadedaitest://oauth/microsoft")!
        let good = URL(string:"fadedaitest://oauth/microsoft?state=a&code=b")!
        precondition(LabServiceRules.callback(good,redirect:redirect,state:"a") == "b")
        precondition(LabServiceRules.callback(good,redirect:redirect,state:"x") == nil)
        precondition(LabServiceRules.callback(URL(string:good.absoluteString + "&state=a")!,redirect:redirect,state:"a") == nil)
        for url in ["http://tools.example.org/mcp","https://127.0.0.1","https://test:pass@example.org","https://tools.example.org/mcp?token=wrong"] {
            precondition(LabServiceRules.server(url) == nil)
        }
        precondition(LabServiceRules.server("https://tools.example.org/mcp") != nil)
        precondition(!LabServices.validKey("a\r\nAuthorization: hello"))
        print("PASS OAuth state, HTTPS routing, header validation")

        let shape:[String:Any] = ["name":"search","annotations":["readOnlyHint":true],
                                  "inputSchema":["type":"object","properties":["q":["type":"string"]],"required":["q"]]]
        let tool = LabMCPTool(shape)!
        precondition(!tool.accepts("{}") && !tool.accepts(#"{"q":"ok","extra":"!"}"#))
        precondition(tool.accepts(#"{"q":"ok"}"#))
        var write = shape
        write["annotations"] = ["readOnlyHint":true,"destructiveHint":true]
        precondition(LabMCPTool(write) == nil)
        write["annotations"] = nil
        precondition(LabMCPTool(write) == nil)
        print("PASS MCP explicit read scope and fixed JSON arguments")
        var complex = shape
        let query:[String:Any] = ["anyOf":[["type":"null"],["type":"string","maxLength":5]]]
        let defs:[String:Any] = ["Shape":["type":"object","properties":["q":query],"required":["q"]]]
        let options:[String:Any] = ["type":"string","enum":Array(repeating:"long-option",count:250)]
        let props:[String:Any] = ["filter":["$ref":"#/$defs/Shape"],"options":options,"x":["type":["integer","null"]]]
        complex["inputSchema"] = ["type":"object","properties":props,"$defs":defs,"required":["filter"]]
        let filter = LabMCPTool(complex)!
        let compact = try filter.compactSchema()
        precondition(compact.contains("filter") && compact.contains("maxLength") && compact.contains("\"x\"") && !compact.contains("options"))
        precondition(filter.accepts(#"{"filter":{"q":"test"},"x":1}"#))
        precondition(!filter.accepts(#"{"filter":{"q":"too long"}}"#))
        let nested = filter.fieldStrings(#"{"filter":{"q":"test"},"x":1}"#)
        precondition(nested?["filter"] == #"{"q":"test"}"#)
        complex["inputSchema"] = ["type":"object","properties":["q":["$ref":"https://example.org"]]]
        precondition(LabMCPTool(complex) == nil)
        complex["inputSchema"] = ["type":"object","properties":["q":["$ref":"#/$defs/Loop"]],"$defs":["Loop":["$ref":"#/$defs/Loop"]]]
        precondition(LabMCPTool(complex) == nil)
        print("PASS compact schema budget, local refs, nullable Pydantic fields, recursive refs and external refs blocked")

        var pages = 0
        LabServices.mock = { request in
            pages += 1
            precondition(request.url?.host == "backend.composio.dev" && request.url?.path == "/api/v3/connected_accounts")
            precondition(request.url?.query?.contains("user_ids=test%2B1") == true)
            precondition(request.value(forHTTPHeaderField:"x-api-key") == "key" && request.httpMethod == "GET")
            func entry(_ id:String,_ user:String,_ slug:String,_ status:String,disabled:Bool = false) -> [String:Any] {
                ["id":id,"user_id":user,"toolkit":["slug":slug],"status":status,"is_disabled":disabled,
                 "state":["oauth_token":"secret"],"alias":"secret"]
            }
            if pages == 1 {
                return ["items":[entry("ca_alice","test+1","gmail","ACTIVE"),
                                 entry("ca_other","someone","gmail","ACTIVE"),
                                 entry("ca_unknown","test+1","unknown_toolkit","ACTIVE"),
                                 entry("ca_shared","test+1","gmail","ACTIVE").merging(["experimental":["account_type":"SHARED"]]) { $1 }],
                        "next_cursor":"page=2"]
            }
            precondition(request.url?.query?.contains("cursor=page%3D2") == true)
            return ["items":[entry("ca_alice","test+1","gmail","ACTIVE"),
                             entry("ca_drive","test+1","google_drive","ACTIVE",disabled:true),
                             entry("ca_invalid","test+1","outlook","EXPIRED")]]
        }
        let visible = try await LabServices.discover(user:"test+1",key:"key")
        precondition(pages == 2 && visible.count == 3 && visible.filter(\.usable).map(\.id) == ["ca_alice"])
        precondition(visible.allSatisfy { !$0.title.contains("secret") })
        print("PASS Composio pagination, exact user, private supported accounts only, disabled/expired, no raw state")

        var link = "https://connect.composio.dev/link/lk_ok"
        var scope = "ac_demo"
        LabServices.mock = { request in
            precondition(request.value(forHTTPHeaderField:"x-api-key") == "key")
            switch request.url?.path {
            case "/api/v3/auth_configs":
                let good:[String:Any] = ["id":"ac_demo","status":"ENABLED","toolkit":["slug":"gmail"],
                                       "is_composio_managed":true,"auth_scheme":"OAUTH2"]
                var invalid = good
                invalid["id"] = "ac_bad"
                invalid["is_composio_managed"] = false
                return ["items":[good,invalid]]
            case "/api/v3/connected_accounts/link":
                let arguments = try JSONDecoder().decode([String:String].self,from:request.httpBody!)
                precondition(arguments == ["auth_config_id":"ac_demo","user_id":"user"])
                return ["connected_account_id":"ca_demo","redirect_url":link,"link_token":"lk_ok"]
            case "/api/v3/connected_accounts":
                return ["items":[["id":"ca_demo","user_id":"user","toolkit":["slug":"gmail"],
                                   "auth_config":["id":scope],"status":"ACTIVE"]]]
            default: fatalError("Unexpected call")
            }
        }
        let configs = try await LabServices.authConfigs(key:"key")
        precondition(configs.count == 1)
        let (login,url) = try await LabServices.login(configs[0],user:"user",key:"key")
        let candidate = try await LabServices.confirm(login,key:"key")
        precondition(candidate.id == "ca_demo" && url.absoluteString == link)
        scope = "ac_wrong"
        await denied { _ = try await LabServices.confirm(login,key:"key") }
        for bad in ["https://connect.composio.dev.evil.org/link/lk_ok","https://connect.composio.dev/link/lk_bad",
                    "https://connect.composio.dev/link/lk_ok?callback=https://example.org"] {
            link = bad
            await denied { _ = try await LabServices.login(configs[0],user:"user",key:"key") }
        }
        print("PASS Composio managed config, matched private account, forbidden hosts, URL tokens and redirect parameters")

        var profile = "a@example.org"
        var calls = 0
        LabServices.mock = { request in
            if request.url?.path == "/api/v3/connected_accounts" {
                return ["items":[["id":"ca_alice","user_id":"test","toolkit":["slug":"gmail"],"status":"ACTIVE"]]]
            }
            calls += 1
            precondition(request.url?.absoluteString == "https://backend.composio.dev/api/v3/tools/execute/proxy")
            precondition(request.httpMethod == "POST" && request.value(forHTTPHeaderField:"x-api-key") == "dummy-test-key")
            let body = try JSONDecoder().decode([String:String].self,from:request.httpBody!)
            precondition(body["method"] == "GET" && body["user_id"] == "test" && body["connected_account_id"] == "ca_alice")
            let url = URL(string:body["endpoint"]!)!
            precondition(url.host == "gmail.googleapis.com")
            let data:[String:Any]
            if url.path.hasSuffix("/profile") {
                precondition(url.query == "fields=emailAddress")
                data = ["emailAddress":profile]
            }
            else if url.path.hasSuffix("/messages") {
                precondition(url.query?.contains("in%3Ainbox") == true)
                data = ["messages":[["id":"mail1","threadId":"thread1"]]]
            } else {
                let payload:[String:Any] = ["mimeType":"text/plain","headers":[["name":"Subject","value":"Test"]],
                                            "body":["data":Data("Hej".utf8).base64EncodedString()]]
                let msg:[String:Any] = ["id":"mail1","threadId":"thread1","payload":payload]
                switch url.path {
                case "/gmail/v1/users/me/messages/mail1": data = msg
                case "/gmail/v1/users/me/threads/thread1": data = ["id":"thread1","messages":[msg]]
                default: fatalError("Unexpected endpoint")
                }
            }
            return ["status":200,"data":data]
        }
        await denied { _ = try await LabServices.composio(.gmail,user:"test",account:"",key:"dummy-test-key") }
        precondition(calls == 0)
        let account = try await LabServices.composio(.gmail,user:"test",account:"ca_alice",key:"dummy-test-key")
        try LabServices.install(account,owner:alice)
        let otherRows = try LabServices.accounts(bob)
        precondition(otherRows.isEmpty)
        let grant = LabServices.quickGmail(owner:alice)!
        precondition(grant.id == account.id && LabServices.quickGmail(owner:bob) == nil)
        let second = LabServiceAccount(mode:.composio,service:.gmail,label:"b@example.org",token:account.token,client:"test",subject:"ca_second")
        try LabServices.install(second,owner:alice)
        precondition(LabServices.quickGmail(owner:alice) == nil)
        try LabServices.disconnect(owner:alice,id:second.id)
        for text in ["Er du på min Gmail?", "Åbn ikke min Gmail"] {
            await denied { _ = try LabServices.access(for:AgentRecord(owner:alice,goal:text,model:"fake"),grant:LabServices.quickGmail(owner:alice)) }
        }
        var record = AgentRecord(owner:alice,goal:"Vis nye mails i indbakken",model:"fake")
        record.conversationID = UUID()
        var wrong = record
        wrong.conversationID = UUID()
        await denied { _ = try LabServices.access(for:AgentRecord(owner:bob,goal:"Vis mail",model:"fake"),grant:grant) }
        let access = try LabServices.access(for:record,grant:grant)!
        await denied { _ = try LabServices.access(for:record,grant:grant) }
        let find = AgentCall(tool:"mail_find",input:"in:inbox")
        await denied { _ = try await access.perform(find,record:wrong) }
        precondition(calls == 1)
        let gmailStatus = try await LabServices.checkIdentity(owner:alice,id:account.id)
        precondition(calls == 2 && gmailStatus.contains("Ingen mails") && !gmailStatus.contains(profile))
        let hit = try await access.perform(find,record:record)
        precondition(hit.output.contains("mail1") && !hit.output.contains("dummy-test-key"))
        record.receipts.append(hit)
        await denied { _ = try await access.perform(AgentCall(tool:"mail_read",input:"madeup"),record:record) }
        let result = try await access.perform(AgentCall(tool:"mail_read",input:"mail1"),record:record)
        precondition(result.output.contains("Hej") && result.verified)
        let thread = try await access.perform(AgentCall(tool:"mail_read",input:"thread:thread1"),record:record)
        precondition(thread.completeMailThreadID == "thread1")
        print("PASS account pinning, bot and thread separation, one grant, Gmail search, message and thread")

        let store = try AgentTaskStore(path:":memory:")
        for goal in ["Har jeg fået nye e-mails som jeg skal tage stilling til?",
                     "Kan du kigge om jeg har fået vigtig e-mails"] {
            let ask = AgentRecord(owner:alice,goal:goal,model:"fixture")
            try store.save(ask)
            let inbox = try LabServices.access(for:ask,grant:LabServiceGrant(owner:alice,row:account))!
            let reviewed = try await PhoneAgentLoop(store:store).run(ask.id,tools:inbox.specs,
                model:{ _,_ in throw DirectError.rejected },
                execute:{ try await inbox.perform($0,record:$1) },useMemory:false,requiredReads:["mail_find"],planning:true,compactProfile:true)
            precondition(reviewed.state == .completed && reviewed.answer.contains("Test"))
            precondition(reviewed.calls.count == 1 && reviewed.calls.first?.tool == "mail_find" &&
                         reviewed.calls.first?.input == "in:inbox" && reviewed.receipts.count == 1 && reviewed.deliveryEvidence == Set(reviewed.receipts.map { $0.id }))
        }
        print("PASS PhoneAgentLoop classified Danish Gmail triage, confirmed result from fixture only")

        profile = "wrong@example.org"
        await denied { _ = try await LabServices.checkIdentity(owner:alice,id:account.id) }
        await denied { _ = try await access.perform(find,record:record) }
        try LabServices.disconnect(owner:alice,id:account.id)
        let before = calls
        await denied { _ = try await access.perform(find,record:record) }
        precondition(calls == before)
        print("PASS changed identity and disconnected account blocked")
        try await checkOtherServices(alice,tool,shape)
        try await checkCatalog()
        try await checkIdentityOnly()
    }
}
#endif
