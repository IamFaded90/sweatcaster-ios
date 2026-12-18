#if LAB_SERVICE_TESTS
import Foundation
import PhoneAgentCore

// Exercises the actual view model. The fixture never contacts a mailbox or a model.
@main @MainActor struct LabChatAccessChecks {
    static func main() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let chat = LabChat(root:root)
        let query = "Har du adgang til min Gmail?"
        chat.draft = query
        chat.sendFromComposer()
        precondition(chat.localAccessPrompt && chat.assistant?.gmail == true && chat.assistant?.statusOnly == true)
        precondition(chat.current == nil && chat.rows.isEmpty && !chat.busy && chat.draft == query)
        chat.assistant = nil
        chat.draft = "Hvilke forbindelser kan du bruge?"
        chat.sendFromComposer()
        precondition(chat.assistant?.gmail == false && chat.assistant?.statusOnly == true && chat.rows.isEmpty)
        chat.assistant = nil
        precondition(!LabChat.accessQuestion("Vis mine forbindelser og læs min mail"))
        chat.draft = ""
        print("PASS model-free status for Gmail and bot services without tool selection")
        let model = GGUFPhoneModel(uuid:UUID(),url:root.appendingPathComponent("fixture.gguf"),bytes:1048576)
        chat.models = [model]
        chat.choose(model)
        let owner = chat.bot.id
        #if LAB_CHAT_FIXTURE
        for greeting in ["Godmorgen igen 👋", "Hello again!", "Hej med dig igen."] {
            precondition(AgentChatIntent.classify(greeting,hasSharedMaterial:false) == .conversation)
            precondition(AgentChatIntent.classify(greeting,hasSharedMaterial:true) == .automatic)
        }
        precondition(AgentChatIntent.classify("Hej, tjek vejret igen",hasSharedMaterial:false) == .automatic)
        precondition(AgentChatIntent.classify("Hello again, send this",hasSharedMaterial:false) == .automatic)
        let sampleRoot = root.appendingPathComponent("speech-test")
        let talking = LabChat(root:sampleRoot)
        talking.models = [model]
        talking.choose(model)
        let speaker = talking.bot.id
        let voice = LabVoiceSettings(automatic:true)
        precondition(talking.navigate { directory in try directory.editBot(speaker) { $0.setSpeech(voice) } })
        GGUFPhoneRuntime.fixture = { _ in "Hej! Hvad kan jeg hjælpe dig med?" }
        talking.draft = "Hej"
        talking.send()
        for _ in 0..<200 where talking.busy { try await Task.sleep(nanoseconds:5_000_000) }
        precondition(talking.rows.last?.state == .completed && talking.spokenReply == talking.rows.last?.id)
        let turn = UUID()
        talking.draft = "Hej igen"
        talking.sendFromComposer(voiceTurn:turn)
        for _ in 0..<200 where talking.busy { try await Task.sleep(nanoseconds:5_000_000) }
        precondition(talking.voiceResponse?.turn == turn && talking.voiceResponse?.answer == talking.rows.last?.id)
        precondition(talking.spokenReply == nil && talking.rows.count == 2)
        talking.draft = "Tjek min indbakke for nye mails"
        talking.sendFromComposer(voiceTurn:UUID())
        precondition(talking.voiceResponse?.turn == turn && !talking.busy && talking.mailRequest != nil)
        talking.mailRequest = nil
        talking.web = true
        talking.sendFromComposer(voiceTurn:UUID())
        precondition(talking.mailRequest == nil && !talking.busy && talking.rows.count == 2)
        talking.web = false
        talking.draft = ""
        let restored = LabChat(root:sampleRoot)
        precondition(restored.bot.speech.readsNewAnswers && restored.spokenReply == nil)
        precondition(talking.navigate { $0.addThread() })
        precondition(talking.spokenReply == nil)
        let remote = LabVoiceSettings(choice:.init(kind:.eleven,id:"mock",name:"Test"),automatic:true)
        precondition(talking.navigate { directory in try directory.editBot(speaker) { $0.setSpeech(remote) } })
        talking.draft = "Hej igen"
        talking.sendFromComposer(voiceTurn:UUID())
        precondition(!talking.busy && talking.rows.isEmpty && !talking.draft.isEmpty && !talking.canTalkLocally)
        print("PASS one local conversation result, handoff for mail consent, no implicit web or online voice")
        talking.send()
        for _ in 0..<200 where talking.busy { try await Task.sleep(nanoseconds:5_000_000) }
        precondition(talking.rows.last?.state == .completed && talking.spokenReply == nil,
                     "\(talking.spokenReply == nil) · \(talking.notice) · \(talking.rows.last?.message ?? "No response") · \(talking.current != nil)")
        GGUFPhoneRuntime.fixture = nil
        print("PASS automatic voice only for a newly completed local readout, no replay after reopening, no automatic ElevenLabs")
        // A newly installed schema should be suggested in ordinary chat.
        // Candidate selection must neither contact the tool nor count as consent.
        let endpoint = "https://museum.example.org/openapi.json"
        var fetches = 0
        LabServices.mock = { request in
            precondition(request.url?.absoluteString == endpoint)
            fetches += 1
            let op:[String:Any] = ["operationId":"lookupOpening","summary":"Åbningstider på museet"]
            return ["openapi":"3.1.0","servers":[["url":"/v1"]],"paths":["/opening":["get":op]]]
        }
        let museum = try await LabServices.openAPI(endpoint,key:"",apiKey:false)
        try LabServices.install(museum,owner:owner)
        let inquiry = "Hvornår åbner museet på torsdag?"
        let expected = LabCatalogStore.suggestions(owner:owner,goal:inquiry).first!
        var proposals = 0
        GGUFPhoneRuntime.fixture = { prompt in
            precondition(prompt.contains("lookupOpening") && !prompt.contains(endpoint))
            proposals += 1
            return #"{"subject":"museum","name":"lookupOpening","id":"T0"}"#
        }
        chat.draft = inquiry
        chat.sendFromComposer()
        chat.sendFromComposer()
        for _ in 0..<200 where chat.busy { try await Task.sleep(nanoseconds:5_000_000) }
        precondition(chat.toolChoice == expected.id && proposals == 1 && fetches == 1)
        precondition(chat.connection == nil && chat.rows.isEmpty && chat.draft == inquiry)
        chat.toolChoice = nil
        GGUFPhoneRuntime.fixture = nil
        try LabServices.disconnect(owner:owner,id:museum.id)
        print("PASS local composer suggests newly installed tool once without permission or service calls")
        #endif
        let ask = "Har jeg fået nye e-mails som jeg skal tage stilling til?"
        chat.draft = ask
        chat.send()
        precondition(chat.mailRequest == ask && chat.quickMail == nil && chat.rows.isEmpty && !chat.busy)
        var calls = 0
        LabServices.mock = { request in
            calls += 1
            if request.url?.path == "/api/v3/connected_accounts" {
                return ["items":[["id":"ca_mail","user_id":"test","status":"ACTIVE","toolkit":["slug":"gmail"]]]]
            }
            let body = try JSONDecoder().decode([String:String].self,from:request.httpBody!)
            precondition(body["method"] == "GET" && body["connected_account_id"] == "ca_mail")
            let path = URL(string:body["endpoint"]!)!.path
            let data:[String:Any]
            if path.hasSuffix("/profile") { data = ["emailAddress":"account@example.org"] }
            else if path.hasSuffix("/messages") { data = ["messages":[["id":"mail1","threadId":"thread1"]]] }
            else {
                precondition(path.hasSuffix("/messages/mail1"))
                data = ["id":"mail1","threadId":"thread1","payload":["headers":[["name":"Subject","value":"Test"]]]]
            }
            return ["status":200,"data":data]
        }
        let account = try await LabServices.composio(.gmail,user:"test",account:"ca_mail",key:"dummy-test-key")
        try LabServices.install(account,owner:owner)
        let initial = calls
        chat.send()
        let expired = chat.quickMail!
        let otherAccount = LabServiceAccount(mode:.composio,service:.gmail,label:"second@example.org",
                            token:account.token,client:account.client,subject:"ca_second")
        try LabServices.install(otherAccount,owner:owner)
        chat.confirmMail(expired,question:ask)
        precondition(chat.connection == nil && chat.quickMail == nil && !chat.busy && chat.draft == ask && calls == initial)
        chat.notice = ""
        chat.send()
        precondition(chat.quickMail == nil && chat.mailRequest == ask)
        chat.showAccess(gmail:true)
        let request = chat.assistant!
        let otherGrant = LabServiceGrant(owner:owner,row:otherAccount)
        chat.draft += " ændret"
        precondition(!chat.attach(otherGrant,to:request))
        chat.draft = ask
        precondition(chat.attach(otherGrant,to:request) && chat.connection === otherGrant && calls == initial)
        chat.connection = nil
        try LabServices.disconnect(owner:owner,id:otherAccount.id)
        precondition(!chat.attach(otherGrant,to:request))
        chat.assistant = nil
        chat.draft = query
        chat.sendFromComposer()
        precondition(!chat.attach(expired,to:chat.assistant!) && calls == initial)
        chat.assistant = nil
        chat.draft = ask
        precondition(chat.navigate { directory in try directory.editBot(owner) { $0.permissions = LabBotPermissions(services:false) } })
        chat.sendFromComposer()
        precondition(chat.assistant?.gmail == true && !chat.attach(expired,to:chat.assistant!) && calls == initial)
        chat.assistant = nil
        precondition(chat.navigate { directory in try directory.editBot(owner) { $0.permissions = nil } })
        print("PASS two Gmail identities, changed account, stale draft, permissions off and no content before approval")
        chat.send()
        precondition(chat.quickMail?.id == account.id && chat.draft == ask && calls == initial && chat.rows.isEmpty)
        let grant = chat.quickMail!
        chat.confirmMail(grant,question:ask)
        for _ in 0..<200 where chat.busy { try await Task.sleep(nanoseconds:5_000_000) }
        precondition(chat.connection == nil && chat.rows.count == 1 && chat.rows.first?.state == .completed,chat.notice + (chat.rows.first?.message ?? "Missing result"))
        precondition(chat.rows[0].answer.contains("Test") && chat.rows[0].receipts.first?.tool == "mail_find")
        let after = calls
        chat.draft = ask
        chat.send()
        precondition(chat.quickMail != nil && !chat.busy && after == calls && chat.rows.count == 1)
        chat.grant(chat.quickMail!)
        chat.navigate { try $0.profile(nil,name:"Anden",role:"",look:.sea) }
        precondition(chat.quickMail == nil && chat.connection == nil && chat.rows.isEmpty && chat.draft.isEmpty)
        chat.draft = ask
        chat.send()
        precondition(chat.quickMail == nil && !chat.busy && after == calls)
        chat.navigate { try $0.select(owner) }
        precondition(chat.draft == ask && chat.rows.count == 1 && chat.connection == nil)
        chat.queueDraft()
        precondition(chat.bot.thread.queue?.count == 1 && chat.draft.isEmpty)
        let reopened = LabChat(root:root)
        precondition(reopened.bot.thread.queue?.count == 1 && reopened.rows.count == 1 && reopened.connection == nil)
        print("PASS chat → grant → Gmail triage → receipt → no replay → private bot and queue on reopen")
    }
}
#endif
