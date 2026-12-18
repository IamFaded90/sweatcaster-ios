#if LAB_CLOUD_CHECKS
import Foundation
import PhoneAgentCore

// LabChat + actual GRDB task store. No GGUF, credential, service or network is required.
@main @MainActor struct LabChatCloudChecks {
    static var requests: [String] = []
    static var waitForStop = false

    #if LAB_SERVICE_TESTS
    static var paths:[String] = []
    static var receivedID:UUID?

    static func connected(chat:LabChat,root:URL,owner:UUID,cloudKey:String) async throws {
        let schema = "https://library.example.org/catalog.json"
        let book = "https://library.example.org/v1/books/DK21"
        let goal = "Find titlen på bog DK21"
        let previous = LabCloud.mock
        let before = requests.count
        let count = chat.rows.count
        precondition(chat.current == nil && chat.facts.count == 1)
        defer { LabCloud.mock = previous; LabServices.mock = nil }
        LabServices.mock = { request in
            precondition(request.httpMethod == "GET" && request.value(forHTTPHeaderField:"Authorization") == "Bearer LABNOTREAL")
            guard let url = request.url?.absoluteString else { fatalError() }
            paths.append(url)
            if url == schema {
                let arg:[String:Any] = ["name":"book","in":"path","schema":["type":"string","minLength":1]]
                let op:[String:Any] = ["operationId":"findBook","summary":"Opslag i bøger","parameters":[arg]]
                return ["openapi":"3.1.0","servers":[["url":"/v1"]],"paths":["/books/{book}":["get":op]]]
            }
            precondition(url == book)
            return ["title":"Havblik"]
        }
        let row = try await LabServices.openAPI(schema,key:"LABNOTREAL",apiKey:false)
        try LabServices.install(row,owner:owner)
        defer { try? LabServices.disconnect(owner:owner,id:row.id) }
        guard let tool = row.tools.first, let arguments = tool.arguments(["book":"DK21"]) else { fatalError() }
        let grant = LabServiceGrant(owner:owner,row:row,tool:tool,arguments:arguments)
        paths = []
        receivedID = nil
        LabCloud.mock = { request in
            guard let url = request.url, url.host == "integrate.api.nvidia.com",
                  url.lastPathComponent == "completions", let data = request.httpBody,
                  request.value(forHTTPHeaderField:"Authorization") == "Bearer " + cloudKey else { fatalError() }
            let text = String(decoding:data,as:UTF8.self)
            precondition(!["PrivateRoleExample","PrivateMemoryExample","Velkommen","Hejsa","LABNOTREAL",cloudKey]
                .contains(where: { text.contains($0) }))
            requests.append(text)
            let object = try LabCloudAPI.object(data)
            let prompt = (object["messages"] as? [[String:String]])?.last?["content"] ?? ""
            if prompt.hasPrefix("Felter (* er påkrævet)") {
                precondition(prompt.contains(goal) && prompt.contains("findBook\nbook* string"))
                precondition(![row.id.uuidString,owner.uuidString,row.label,"Opslag i bøger","/books/","minLength","Havblik"]
                    .contains(where: { text.localizedCaseInsensitiveContains($0) }))
                return try JSONSerialization.data(withJSONObject:["choices":[["finish_reason":"stop","message":["content":arguments]]]])
            }
            if prompt.contains("Muligheder:") {
                precondition(prompt.contains(goal) && prompt.contains(#"{"id":"T0","name":"findBook","purpose":""}"#))
                precondition(![row.id.uuidString,owner.uuidString,row.label,"Opslag i bøger","/books/","minLength","Havblik"]
                    .contains(where: { text.localizedCaseInsensitiveContains($0) }))
                let choice = #"{"subject":"Bog","name":"findBook","id":"T0"}"#
                return try JSONSerialization.data(withJSONObject:["choices":[["finish_reason":"stop","message":["content":choice]]]])
            }
            guard prompt.contains("Havblik"), prompt.contains("verified=true"),
                  let raw = prompt.components(separatedBy:"catalog_read, receipt ").last?.prefix(36),
                  let id = UUID(uuidString:String(raw)) else { fatalError(String(prompt.suffix(700))) }
            receivedID = id
            let finish = #"{"finish":"Havblik","evidence":["\#(id.uuidString)"]}"#
            return try JSONSerialization.data(withJSONObject:["choices":[["finish_reason":"stop","message":["content":finish]]]])
        }
        chat.draft = goal
        chat.sendFromComposer()
        guard let proposal = chat.cloudRequest, proposal.grant == nil, proposal.options.count == 1,
              let option = proposal.options.first, option.title == tool.name, option.account == row.id else {
            fatalError(chat.notice)
        }
        precondition(paths.isEmpty && requests.count == before)
        chat.suggestInCloud(proposal)
        try await finish(chat)
        precondition(chat.toolChoice == option.id && chat.connection == nil && chat.cloudRequest == nil)
        precondition(!proposal.run.isCurrent && chat.draft == goal && chat.rows.count == count)
        chat.confirmCloud(proposal)
        precondition(!chat.busy && paths.isEmpty && requests.count == before + 1)
        chat.toolChoice = nil
        print("PASS Cloud suggests only by name without account, description, schema, keys or reads. Tool and result sharing still require approval")

        chat.showAccess()
        precondition(chat.attach(grant,to:chat.assistant!))
        chat.assistant = nil
        chat.draft = "Er du på min Gmail?"
        chat.sendFromComposer()
        precondition(chat.assistant?.statusOnly == true && chat.connection === grant && chat.cloudRequest == nil)
        precondition(paths.isEmpty && requests.count == before + 1)
        chat.assistant = nil
        chat.draft = goal
        print("PASS status question with Cloud enabled preserves a selected tool and sends nothing")
        chat.sendFromComposer()
        guard let cancelled = chat.cloudRequest, cancelled.grant === grant,
              cancelled.run !== proposal.run, cancelled.options.isEmpty else { fatalError(chat.notice) }
        chat.cloudRequest = nil
        chat.confirmCloud(cancelled)
        precondition(!chat.busy && paths.isEmpty && requests.count == before + 1 && chat.rows.count == count && chat.draft == goal)

        chat.sendFromComposer()
        guard let allowed = chat.cloudRequest, allowed.run !== cancelled.run, allowed.grant === grant else { fatalError(chat.notice) }
        precondition(paths.isEmpty && requests.count == before + 1)
        chat.confirmCloud(allowed)
        try await finish(chat)
        guard let item = chat.rows.last, item.state == .completed, let receipt = item.receipts.first else {
            fatalError((chat.rows.last?.message ?? "") + " " + chat.notice)
        }
        precondition(chat.rows.count == count + 1 && item.answer.contains("Havblik") && item.model == allowed.run.modelID)
        precondition(item.calls.count == 1 && item.receipts.count == 1 && receipt.verified && !receipt.changesData)
        precondition(receipt.tool == "catalog_read" && receipt.output.contains("Havblik") && receipt.id == item.calls.first?.id)
        precondition(receipt.id == receivedID && item.deliveryEvidence == [receipt.id])
        let restored = LabChat(root:root)
        precondition(restored.rows.last?.id == item.id && restored.rows.last?.receipts == item.receipts &&
                     restored.rows.last?.deliveryEvidence == [receipt.id] && restored.connection == nil)
        precondition(requests.count == before + 2 && paths.filter { $0 == book }.count == 1)
        let fields = try LabCloudFields(owner:owner,entry:option,goal:goal)
        let priorPaths = paths
        precondition(fields.preview == "findBook\nbook* string" && requests.count == before + 2)
        let draft = try await fields.confirmedDraft()
        precondition(draft == arguments && paths == priorPaths && chat.connection == nil)
        do {
            _ = try await fields.confirmedDraft()
            fatalError("Replayed an approved field draft")
        } catch DirectError.changed {}
        precondition(requests.count == before + 3 && paths == priorPaths)
        print("PASS Cloud field proposal without GGUF, no account, prior data or schema details, no replay or tool permission")
        chat.remove(item)
        precondition(chat.rows.count == count)
        print("PASS Cloud + connected OpenAPI without GGUF, no access before consent, one read and one grounded reply, isolated history and durable receipt")
    }
    #endif

    static func finish(_ chat: LabChat) async throws {
        for _ in 0..<500 where chat.busy { try await Task.sleep(nanoseconds:5_000_000) }
        precondition(!chat.busy,"Timed out")
    }

    static func main() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let chat = LabChat(root:root)
        let first = chat.bot.id
        precondition(chat.navigate { try $0.profile(nil,name:"Testbot",role:"PrivateRoleExample",look:.iris) })
        let owner = chat.bot.id
        precondition(owner != first)
        defer { try? LabCloud.purge(owner:owner); LabCloud.mock = nil }
        let key = "nvapi-" + String(repeating:"z",count:40)
        let model = "cloud:nvidia:nvidia/nemotron-3.5-bolt-e4b"
        LabCloud.mock = { request in
            guard let url = request.url, url.host == "integrate.api.nvidia.com",
                  request.value(forHTTPHeaderField:"Authorization") == "Bearer " + key else { fatalError() }
            if url.lastPathComponent == "models" {
                return Data(#"{"data":[{"id":"nvidia/nemotron-3.5-bolt-e4b"},{"id":"z-ai/glm-5.3-flash"}]}"#.utf8)
            }
            guard url.lastPathComponent == "completions", let data = request.httpBody else { fatalError() }
            let text = String(decoding:data,as:UTF8.self)
            precondition(!text.contains(key) && !text.contains("PrivateRoleExample") &&
                         !text.contains("PrivateMemoryExample") && !text.contains("other-bot"))
            requests.append(text)
            if waitForStop { try await Task.sleep(nanoseconds:10_000_000_000) }
            if text.contains("Omskriv svaret") {
                return Data(#"{"choices":[{"finish_reason":"stop","message":{"content":"{\"finish\":\"Velkommen!\",\"evidence\":[]}"}}]}"#.utf8)
            }
            return Data(#"{"choices":[{"finish_reason":"stop","message":{"content":"Velkommen til denne prøve."}}]}"#.utf8)
        }
        try await LabCloud.refresh(owner:owner,provider:.nvidia,newKey:key)
        var settings = LabCloudSettings()
        settings.freeOnly = false
        settings.select(.nvidia)
        try LabCloud.configure(owner:owner,settings:settings)
        chat.refreshCloud()
        chat.models = []
        precondition(chat.cloudLabel?.contains("NVIDIA") == true && chat.current == nil)

        chat.draft = "Hej"
        chat.send()
        guard let changed = chat.cloudRequest else { fatalError(chat.notice) }
        precondition(changed.run.isCurrent && changed.run.modelID == model && !chat.busy)
        chat.draft = "Hejsa"
        chat.confirmCloud(changed)
        precondition(chat.cloudRequest == nil && requests.isEmpty && chat.rows.isEmpty && !chat.busy)
        chat.send()
        guard let updated = chat.cloudRequest else { fatalError(chat.notice) }
        chat.attachment = "Tilføjet bagefter"
        chat.confirmCloud(updated)
        precondition(chat.cloudRequest == nil && requests.isEmpty && chat.rows.isEmpty && !chat.busy)
        chat.attachment = nil
        chat.send()
        guard let cancelled = chat.cloudRequest else { fatalError(chat.notice) }
        chat.cloudRequest = nil // user dismisses consent
        chat.confirmCloud(cancelled)
        precondition(requests.isEmpty && chat.rows.isEmpty && !chat.busy && chat.draft == "Hejsa")
        chat.send()
        guard let grant = chat.cloudRequest else { fatalError(chat.notice) }
        chat.confirmCloud(grant)
        try await finish(chat)
        precondition(!grant.run.isCurrent)
        guard let result = chat.rows.first else { fatalError(chat.notice) }
        precondition(chat.rows.count == 1 && requests.count == 1 && result.owner == owner && result.model == model)
        precondition(result.state == .completed && result.answer == "Velkommen til denne prøve." && result.cloudProvider == grant.run.label)
        precondition(!result.instructions.contains("PrivateRoleExample") && !result.instructions.contains(key))
        chat.remember("PrivateMemoryExample",item:result)
        precondition(chat.facts.count == 1)
        print("PASS chat with no local GGUF, stale draft and attachment, consent dismissal, explicit grant, private role")

        chat.draft = "Goddag"
        chat.send()
        guard let second = chat.cloudRequest else { fatalError(chat.notice) }
        precondition(second.run !== grant.run && requests.count == 1)
        waitForStop = true
        chat.confirmCloud(second)
        for _ in 0..<100 where requests.count < 2 { try await Task.sleep(nanoseconds:5_000_000) }
        chat.stop()
        try await finish(chat)
        waitForStop = false
        guard let interrupted = chat.rows.last else { fatalError(chat.notice) }
        precondition(requests.count == 2 && !requests.last!.contains("Hejsa") && interrupted.state == .paused)
        precondition(interrupted.answer.isEmpty && chat.rows.count == 2)
        let reopened = LabChat(root:root)
        precondition(reopened.rows.count == 2 && reopened.bot.id == owner && reopened.cloudRequest == nil)
        precondition(reopened.rows.first?.id == result.id && reopened.rows.first?.answer == result.answer)
        guard let saved = reopened.rows.last else { fatalError(reopened.notice) }
        reopened.send(resuming:saved)
        guard let fresh = reopened.cloudRequest else { fatalError(reopened.notice) }
        precondition(fresh.run.modelID == interrupted.model && requests.count == 2)
        reopened.confirmCloud(fresh)
        try await finish(reopened)
        precondition(requests.count == 3 && reopened.rows.count == 2)
        precondition(reopened.rows.last?.state == .completed && reopened.rows.last?.id == interrupted.id)
        print("PASS cancel during request, reopen, second grant and resume same task, no history/memory leaked")

        reopened.revise = result.id
        reopened.draft = "Omskriv svaret.\nBrug kortere sætninger."
        reopened.send()
        guard let editing = reopened.cloudRequest else { fatalError(reopened.notice) }
        precondition(editing.run.modelID == result.model && editing.revision == result.id && editing.editing == result)
        reopened.confirmCloud(editing)
        try await finish(reopened)
        guard let revised = reopened.rows.first(where: { $0.id == result.id }) else { fatalError(reopened.notice) }
        precondition(reopened.rows.count == 2 && revised.state == .completed && revised.model == result.model &&
                     revised.answer == "Velkommen!" && revised.cloudProvider == result.cloudProvider,
                     revised.message + " " + reopened.notice + " " + revised.answer)
        #if LAB_SERVICE_TESTS
        try await connected(chat:reopened,root:root,owner:owner,cloudKey:key)
        #endif
        let total = requests.count
        precondition(total > 3)
        reopened.draft = "Hej"
        reopened.send()
        guard let stale = reopened.cloudRequest else { fatalError(reopened.notice) }
        reopened.revise = result.id
        reopened.confirmCloud(stale)
        precondition(!reopened.busy && reopened.rows.count == 2 && requests.count == total)
        reopened.revise = nil
        reopened.send()
        guard let old = reopened.cloudRequest else { fatalError(reopened.notice) }
        try LabCloud.configure(owner:owner,settings:settings)
        precondition(!old.run.isCurrent)
        reopened.confirmCloud(old)
        precondition(!reopened.busy && requests.count == total && reopened.draft == "Hej")
        reopened.send()
        guard let foreign = reopened.cloudRequest else { fatalError(reopened.notice) }
        precondition(reopened.navigate { try $0.select(first) })
        precondition(reopened.cloudLabel == nil && reopened.cloudRequest == nil && reopened.facts.isEmpty)
        reopened.draft = "other-bot"
        reopened.confirmCloud(foreign)
        precondition(!reopened.busy && reopened.rows.isEmpty && requests.count == total)
        reopened.purge(owner:owner,thread:nil)
        precondition(!LabCloud.hasKey(owner,.nvidia) && LabCloud.label(owner:owner) == nil)
        precondition(reopened.draft == "other-bot" && reopened.bot.id == first)
        print("PASS changed revision, settings revocation, bot switch, stale approval, purge without touching other bot")
    }
}
#endif
