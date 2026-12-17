import Foundation
import XCTest
@testable import PhoneAgentCore

@MainActor final class ContinuationTests: XCTestCase {
    func testCardLanguageMustBeGroundedAndDanishEnglishLabelsCanMatch() throws {
        let value=CardSaleEvidence.Identity(name:"Pikachu",language:"English",set:"Base",number:"58/102",variant:"Unlimited",grade:"Raw")
        XCTAssertTrue(value.languageIsIn("Aflæst sprog: engelsk"))
        XCTAssertTrue(value.languageIsIn("English card sold"))
        XCTAssertFalse(value.languageIsIn("Japanese card sold"))
        XCTAssertFalse(value.languageIsIn("No language visible"))
        XCTAssertFalse(value.languageIsIn("englishness"))
    }
    func testDestinationMustMatchOneVerifiedAccountAndCalendarFromThisTask() throws {
        let a=AgentDestination(calendarID:"a",sourceID:"account-a",calendarName:"Privat",sourceName:"Konto A")
        let b=AgentDestination(calendarID:"b",sourceID:"account-b",calendarName:"Privat",sourceName:"Konto B")
        var task=AgentRecord(owner:UUID(),goal:"Opret aftale",model:"local")
        let call=AgentCall(tool:"calendar_list",input:"0")
        let output=String(decoding:try JSONEncoder().encode(AgentDestination.Snapshot(summary:"Dagens aftaler",destinations:[a,b])),as:UTF8.self)
        let fields=["calendarID":"a","sourceID":"account-a","calendarName":"Privat","sourceName":"Konto A"]
        XCTAssertThrowsError(try AgentDestination.validated(fields,task:task,readTool:"calendar_list"))
        task.receipts=[.init(call:call,output:output,verified:true)]
        XCTAssertEqual(try AgentDestination.validated(fields,task:task,readTool:"calendar_list"),a)
        var mixed=fields;mixed["sourceID"]="account-b"
        XCTAssertThrowsError(try AgentDestination.validated(mixed,task:task,readTool:"calendar_list"))
        XCTAssertThrowsError(try AgentDestination.validated(fields,task:task,readTool:"reminder_list"))
        let other=AgentRecord(owner:UUID(),goal:"Opret aftale",model:"local")
        XCTAssertThrowsError(try AgentDestination.validated(fields,task:other,readTool:"calendar_list"))
    }
    func testFinishCallAliasStillRequiresThisTasksVerifiedReceipt() async throws {
        let db=try AgentTaskStore(),loop=PhoneAgentLoop(store:db)
        let task=AgentRecord(owner:UUID(),goal:"Gem",model:"local");try db.save(task)
        var turns=0
        let result=try await loop.run(task.id,tools:[.init("document_create","Gem",changesData:true)],model:{ _,_ in
            turns += 1
            if turns == 1 { return "{\"tool\":\"document_create\",\"input\":{\"title\":\"T\",\"text\":\"Data\"}}" }
            let id=try db.load(task.id).receipts[0].id
            return "{\"tool\":\"finish\",\"input\":\"Gemt\",\"evidence\":[\"\(id)\"]}"
        },execute:{ call,_ in .init(call:call,output:"Saved",verified:true,changesData:true) })
        XCTAssertEqual(result.state,.completed)
        let other=AgentRecord(owner:UUID(),goal:"Gem",model:"local");try db.save(other)
        let denied=try await loop.run(other.id,tools:[],model:{ _,_ in
            "{\"tool\":\"finish\",\"input\":\"Gemt\",\"evidence\":[\"\(result.receipts[0].id)\"]}"
        },execute:{ _,_ in throw PhoneAgentError.missing },limit:2)
        XCTAssertNotEqual(denied.state,.completed)
    }
    func testReviewCannotTreatGeneratedDraftOrClippedNumberAsSource() throws {
        var task = AgentRecord(owner:UUID(),goal:"Sammenlign",model:"local",context:"Source facts")
        let call = AgentCall(tool:"document_create",input:"generated secret")
        task.calls=[call];task.receipts=[.init(call:call,output:String(repeating:"x",count:296)+" 200 DKK",verified:true,changesData:true)]
        let prompt=try XCTUnwrap(AgentResultReview.prompts(task:task,candidate:"7700 DKK").first)
        XCTAssertFalse(prompt.contains("generated secret"));XCTAssertFalse(prompt.contains(String(repeating:"x",count:200)))
        XCTAssertTrue(prompt.contains("NEW artifact"));XCTAssertTrue(prompt.contains("7700 DKK"))
        let calculation=AgentCall(tool:"calculator",input:"100+200")
        task.calls.append(calculation);task.receipts.append(.init(call:calculation,output:"300",verified:true))
        let withProof=try XCTUnwrap(AgentResultReview.prompts(task:task,candidate:"300").first)
        XCTAssertTrue(withProof.contains(calculation.id.uuidString),"A genuine cited receipt must remain visible to the content checker")
    }
    func testAutoTitleInstructionsAreNotMistakenForDocumentFacts() async throws {
        let db=try AgentTaskStore(),loop=PhoneAgentLoop(store:db)
        var task=AgentRecord(owner:UUID(),goal:"Gem anbefalingen. Køb ikke noget.",model:"local",context:"Prisen er 300 DKK")
        task.requiresArtifact=true;try db.save(task);var turns=0
        let result=try await loop.run(task.id,tools:[.init("document_create","Gem",changesData:true)],model:{ _,_ in
            turns += 1
            if turns == 1 { return "{\"tool\":\"document_create\",\"input\":{\"text\":\"Prisen er 300 DKK\"}}" }
            return "{\"finish\":\"Gemt\",\"evidence\":[\"\(try db.load(task.id).receipts[0].id)\"]}"
        },review:{ prompt,_ in
            // The prohibition must reach the reviewer as an instruction only.
            let sections = prompt.components(separatedBy:"SOURCE DATA (excerpt; absence is not evidence):")
            XCTAssertEqual(sections.count,2)
            XCTAssertTrue(sections.first?.contains("Køb ikke noget") == true)
            XCTAssertFalse(sections.last?.contains("Køb ikke noget") == true)
            XCTAssertTrue(prompt.contains("Prisen er 300 DKK"))
            return "{\"issue\":\"\",\"pass\":true}"
        },execute:{call,_ in .init(call:call,output:"Gemt og genlæst",verified:true,changesData:true) })
        XCTAssertEqual(result.state,.completed)
        XCTAssertTrue(result.answer.contains("300 DKK"))
    }
    func testMissingDocumentContentIsCorrectedBeforeAnyWriteCheckpoint() async throws {
        let db = try AgentTaskStore(),loop = PhoneAgentLoop(store:db)
        let task = AgentRecord(owner:UUID(),goal:"Gem",model:"local");try db.save(task)
        var turns=0,writes=0
        let result=try await loop.run(task.id,tools:[.init("document_create","Gem",changesData:true)],model:{ _,_ in
            turns += 1
            if turns == 1 { return "{\"tool\":\"document_create\",\"input\":{\"title\":\"T\"}}" }
            if turns == 2 {
                XCTAssertFalse(try db.load(task.id).executing)
                return "{\"tool\":\"document_create\",\"input\":{\"title\":\"T\",\"text\":\"Data\"}}"
            }
            let id=try db.load(task.id).receipts.last!.id
            return "{\"finish\":\"Gemt\",\"evidence\":[\"\(id)\"]}"
        },execute:{ call,_ in writes += 1;return .init(call:call,output:"Saved",verified:true,changesData:true) })
        XCTAssertEqual(result.state,.completed);XCTAssertEqual(writes,1)
    }
    func testCorrectionCanRevokeSavingWithoutResettingTask() async throws {
        let db = try AgentTaskStore(),loop = PhoneAgentLoop(store:db),owner=UUID()
        var old = AgentRecord(owner:owner,goal:"Gem anbefalingen",model:"local")
        old.requiresArtifact=true;old.state = .completed;try db.save(old)
        let revised=try db.revise(old.id,owner:owner,message:"Ret tallet, men gem ikke en ny fil")
        XCTAssertEqual(revised.requiresArtifact,false)
        let result=try await loop.run(old.id,tools:[.init("document_create","Gem",changesData:true)],model:{ _,_ in
            "{\"tool\":\"document_create\",\"input\":{\"title\":\"T\",\"text\":\"Data\"}}"
        },execute:{ _,_ in XCTFail("Revoked saving must not run");throw PhoneAgentError.missing },limit:2)
        XCTAssertNotEqual(result.state,.completed);XCTAssertTrue(result.receipts.isEmpty)
    }
    func testToolDiscoveryDoesNotGrantAccessOrProveTaskCompletion() async throws {
        let allowed = [AgentToolDiscovery.spec,AgentToolSpec("calculator","One expression")]
        XCTAssertThrowsError(try AgentToolDiscovery.describe("mail_read",allowed:allowed))
        XCTAssertEqual(try AgentToolDiscovery.names("[\"calculator\"]",allowed:allowed),["calculator"])
        let db = try AgentTaskStore(),loop = PhoneAgentLoop(store:db)
        let task = AgentRecord(owner:UUID(),goal:"Beregn beløbet",model:"local");try db.save(task)
        var turn=0
        let result = try await loop.run(task.id,tools:allowed,model:{ _,_ in
            turn += 1
            if turn == 1 { return "{\"tool\":\"tool_help\",\"input\":\"calculator\"}" }
            let id = try db.load(task.id).receipts[0].id
            return "{\"finish\":\"Beregnet\",\"evidence\":[\"\(id)\"]}"
        },execute:{ call,_ in .init(call:call,output:try AgentToolDiscovery.describe(call.input,allowed:allowed),verified:true) },limit:3)
        XCTAssertNotEqual(result.state,.completed); XCTAssertFalse(result.resultsChecked)
        XCTAssertEqual(result.describedTools,["calculator"])
    }
    func testToolDiscoveryRanksOnlyAvailableToolsByMeaningfulKeywords() throws {
        let catalog = [
            AgentToolDiscovery.spec,
            AgentToolSpec("web_search", "Søg på offentlige hjemmesider."),
            AgentToolSpec("workspace_read", "Læs en fil i privat arbejdsrum."),
            AgentToolSpec("calendar_list", "Vis kalender og aftaler.")
        ]
        XCTAssertEqual(
            try AgentToolDiscovery.names(#"{"query":"læs fil i arbejdsrum"}"#, allowed: catalog).first,
            "workspace_read"
        )
        XCTAssertFalse(
            try AgentToolDiscovery.names(#"{"query":"kalender aftaler"}"#, allowed: catalog).contains("mail_send")
        )
        XCTAssertThrowsError(try AgentToolDiscovery.names(#"{"query":"mail_send"}"#, allowed: catalog))
    }

    func testShortPromiseContinuesWithinTheSameTaskAndNeverCountsAsDone() async throws {
        let db = try AgentTaskStore()
        let loop = PhoneAgentLoop(store: db)
        let task = AgentRecord(owner: UUID(), goal: "Beregn beløbet fra de to linjer", model: "local")
        try db.save(task)
        XCTAssertFalse(AgentResultReview.promisesUnfinishedWork("Jeg vil tjekke det, når du har givet tilladelse."))
        XCTAssertFalse(AgentResultReview.promisesUnfinishedWork("Vil du have, at jeg tjekker det?"))
        var passes = 0
        var performed = 0
        let result = try await loop.run(task.id, tools: [.init("calculator", "Regn")], model: { _, _ in
            passes += 1
            if passes == 1 { return #"{"finish":"Jeg vil beregne beløbet."}"# }
            if passes == 2 { return #"{"tool":"calculator","input":"20+30"}"# }
            let receipt = try XCTUnwrap(db.load(task.id).receipts.last)
            return "{\"finish\":\"Beløbet er 50.\",\"evidence\":[\"\(receipt.id)\"]}"
        }, execute: { call, _ in
            performed += 1
            return .init(call: call, output: "50", verified: true)
        })
        XCTAssertEqual(performed, 1)
        XCTAssertEqual(result.state, .completed)
        XCTAssertEqual(result.answer, "Beløbet er 50.")
    }

    func testVerifiedReadIsNotRepeatedAfterAnInterveningTool() async throws {
        let db = try AgentTaskStore()
        let loop = PhoneAgentLoop(store: db)
        let task = AgentRecord(owner: UUID(), goal: "Læs filen og beregn beløbet", model: "local")
        try db.save(task)
        let read = #"{"tool":"workspace_read","input":"a"}"#
        var pass = 0
        var executed: [String] = []
        let result = try await loop.run(task.id, tools: [.init("workspace_read", "Læs"), .init("calculator", "Beregn")],
                                       model: { _, _ in
            pass += 1
            switch pass {
            case 1, 3: return read
            case 2: return #"{"tool":"calculator","input":"20+30"}"#
            default:
                let receipt = try XCTUnwrap(db.load(task.id).receipts.last)
                return "{\"finish\":\"Beløbet er 50.\",\"evidence\":[\"\(receipt.id)\"]}"
            }
        }, execute: { call, _ in
            executed.append(call.tool)
            return .init(call: call, output: "50", verified: true)
        })
        XCTAssertEqual(executed, ["workspace_read", "calculator"])
        XCTAssertEqual(result.state, .completed)
    }

    func testApprovedHandoffRetryReusesOnlyTheSameRecipientTicketAndExcerpt() throws {
        let db = try AgentTaskStore()
        var source = AgentRecord(owner: UUID(), goal: "Vælg en bog", model: "phone")
        source.answer = "Første bog er lang. Anden bog er kort."
        source.state = .completed
        try db.save(source)
        let target = AgentTaskStore.ReviewTarget(owner: UUID(), model: "phone")
        let permitted: Set<UUID> = [target.owner]
        let sent = try db.forkReviews(from: source, excerpt: "Første bog er lang.", mode: .challenge,
                                      recipients: [target], permittedOwners: permitted)
        let retried = try db.forkReviews(from: source, excerpt: "Første bog er lang.", mode: .challenge,
                                         recipients: [target], permittedOwners: permitted)
        XCTAssertEqual(sent, retried)
        XCTAssertEqual(retried.first?.context, "Første bog er lang.")
        XCTAssertThrowsError(try db.forkReviews(from: source, excerpt: "Anden bog er kort.", mode: .challenge,
                                               recipients: [target], permittedOwners: permitted))
    }

    func testReadBackAfterWriteIsNotSuppressedAsADuplicate() async throws {
        let db = try AgentTaskStore()
        let loop = PhoneAgentLoop(store: db)
        let task = AgentRecord(owner: UUID(), goal: "Læs filen, ret værdien og kontrollér ændringen", model: "local")
        try db.save(task)
        let read = #"{"tool":"workspace_read","input":"a"}"#
        var pass = 0
        var executed: [String] = []
        let result = try await loop.run(task.id, tools: [.init("workspace_read", "Læs"),
                                                       .init("write_value", "Ret", changesData: true)],
                                       model: { _, _ in
            pass += 1
            switch pass {
            case 1, 3: return read
            case 2: return #"{"tool":"write_value","input":"50"}"#
            default:
                let receipt = try XCTUnwrap(db.load(task.id).receipts.last)
                return "{\"finish\":\"Beløbet er 50.\",\"evidence\":[\"\(receipt.id)\"]}"
            }
        }, execute: { call, _ in
            executed.append(call.tool)
            return .init(call: call, output: "50", verified: true, changesData: call.tool == "write_value")
        })
        XCTAssertEqual(executed, ["workspace_read", "write_value", "workspace_read"])
        XCTAssertEqual(result.state, .completed)
    }

    func testCompactCatalogKeepsShortArgumentContractsAndDefersOnlyLongSchemas() async throws {
        let db = try AgentTaskStore(), loop = PhoneAgentLoop(store: db)
        let task = AgentRecord(owner: UUID(), goal: "Undersøg materialet", model: "local"); try db.save(task)
        let short = AgentToolSpec("source_read", "Læs materiale. input: tegnposition som streng, fx 0.")
        let long = AgentToolSpec("complex_tool", "Kompleks handling. " + String(repeating: "Detaljeret schema. ", count: 30))
        _ = try await loop.run(task.id, tools: [AgentToolDiscovery.spec, short, long], model: { _,rules in
            XCTAssertTrue(rules.contains(short.summary))
            XCTAssertFalse(rules.contains(long.summary))
            XCTAssertTrue(rules.contains("complex_tool: Kompleks handling"))
            return "{\"question\":\"En afgørende detalje mangler\"}"
        }, execute: { _,_ in throw PhoneAgentError.missing })
    }
    func testSwitchingBotsDoesNotSharePrivateConversationHistory() {
        let a = UUID(), b = UUID(), main = UUID()
        let task = AgentRecord(owner:a,goal:"Privat",model:"local")
        XCTAssertFalse(AgentWorkProjection.permitsHistory(owner:b,recordedOwner:a,taskID:nil,tasks:[task],legacyOwner:main))
        XCTAssertFalse(AgentWorkProjection.permitsHistory(owner:b,recordedOwner:nil,taskID:task.id,tasks:[task],legacyOwner:main))
        XCTAssertFalse(AgentWorkProjection.permitsHistory(owner:b,recordedOwner:nil,taskID:UUID(),tasks:[],legacyOwner:main))
        XCTAssertFalse(AgentWorkProjection.permitsHistory(owner:b,recordedOwner:nil,taskID:nil,tasks:[],legacyOwner:main))
        XCTAssertTrue(AgentWorkProjection.permitsHistory(owner:a,recordedOwner:a,taskID:task.id,tasks:[task],legacyOwner:main))
        XCTAssertTrue(AgentWorkProjection.permitsHistory(owner:main,recordedOwner:nil,taskID:nil,tasks:[],legacyOwner:main))
    }

    func testTaskContextOnlyTravelsToItsOwnerAndOriginalProvider() {
        let owner = UUID(), other = UUID()
        var online = AgentRecord(owner: owner, goal: "Et udkast", model: "test")
        online.cloudProvider = "Provider A"
        let local = AgentRecord(owner: owner, goal: "Privat fil", model: "local")
        let tasks = [local, online]
        XCTAssertTrue(AgentWorkProjection.permitsTaskContext(local.id, owner: owner, destination: nil, tasks: tasks))
        XCTAssertFalse(AgentWorkProjection.permitsTaskContext(local.id, owner: owner, destination: "Provider A", tasks: tasks))
        XCTAssertTrue(AgentWorkProjection.permitsTaskContext(online.id, owner: owner, destination: "Provider A", tasks: tasks))
        XCTAssertFalse(AgentWorkProjection.permitsTaskContext(online.id, owner: owner, destination: "Provider B", tasks: tasks))
        XCTAssertFalse(AgentWorkProjection.permitsTaskContext(online.id, owner: other, destination: "Provider A", tasks: tasks))
        XCTAssertFalse(AgentWorkProjection.permitsTaskContext(online.id, owner: owner, destination: nil, tasks: []))
    }

    func testSessionReopensKnownOwnerAndRequiresChoiceForAmbiguousOrDeletedBots() throws {
        let main = UUID(), a = UUID(), b = UUID()
        let owned = AgentRecord(owner: a, goal: "Tilbud A", model: "lokal")
        let store = try AgentTaskStore(); try store.save(owned)
        let tasks = try store.tasks()
        let legacy = [(owner: Optional<UUID>.none, task: Optional(owned.id))]
        XCTAssertEqual(AgentWorkProjection.sessionOwner(saved: nil, turns: [], tasks: tasks, main: main), main)
        XCTAssertEqual(AgentWorkProjection.sessionOwner(saved: nil, turns: legacy, tasks: tasks, main: main), a)
        XCTAssertNil(AgentWorkProjection.sessionOwner(saved: nil, turns: legacy + [(b, nil)], tasks: tasks, main: main))
        XCTAssertNil(AgentWorkProjection.sessionOwner(saved: nil, turns: [(b, owned.id)], tasks: tasks, main: main))
        XCTAssertFalse(AgentWorkProjection.permitsHistory(owner: b, recordedOwner: b, taskID: owned.id, tasks: tasks, legacyOwner: main))
        XCTAssertNil(AgentWorkProjection.sessionOwner(saved: nil, turns: [(nil, UUID())], tasks: tasks, main: main))
        XCTAssertEqual(AgentWorkProjection.sessionOwner(saved: b, turns: legacy, tasks: tasks, main: main), b)
        XCTAssertEqual(AgentWorkProjection.sessionOwner(saved: main, turns: legacy, tasks: tasks, main: main), main)
        XCTAssertEqual(AgentWorkProjection.availableOwner(a, main: main, profileIDs: [b, a]), a)
        XCTAssertNil(AgentWorkProjection.availableOwner(a, main: main, profileIDs: [b]))
        XCTAssertThrowsError(try store.load(owned.id, owner: b))
    }

    func testPinnedLocalReviewerIsBoundToOneRevisionAndCanOnlyReview() throws {
        let db = try AgentTaskStore()
        var original = AgentRecord(owner: UUID(), goal: "Tjek kilderne", model: "arbejde")
        original.state = .paused
        original.localReviewerID = "kontrol"
        try db.save(original)
        var current = try db.load(original.id, owner: original.owner)
        XCTAssertEqual(current.localReviewer(for: AgentResultReview.rules), "kontrol")
        XCTAssertEqual(current.localReviewer(for: AgentDelivery.secondOpinion), "kontrol")
        XCTAssertNil(current.localReviewer(for: AgentWorkPlan.rules))
        XCTAssertNil(current.localReviewer(for: AgentMessageDraft.rules))
        XCTAssertNil(current.localReviewer(for: "Brug værktøjer"))
        current.cloudProvider = "cloud"
        XCTAssertNil(current.localReviewer(for: AgentResultReview.rules))
        current.cloudProvider = nil
        current.isSharedExcerpt = true
        XCTAssertNil(current.localReviewer(for: AgentDelivery.secondOpinion))
        current.isSharedExcerpt = nil
        current.photoInput = "foto"
        XCTAssertNil(current.localReviewer(for: AgentResultReview.rules))
        let revised = try db.revise(original.id, owner: original.owner, message: "Tilføj en konklusion", expected: original)
        XCTAssertNil(revised.localReviewerID)
    }

    func testSupplementaryPhotoKeepsOriginalAndCanResumeExactlyOnceForTheSameOwner() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".sqlite")
        defer { try? FileManager.default.removeItem(at: url) }
        let owner = UUID(), extra = UUID()
        var first = AgentRecord(owner: owner, goal: "Identificer kortet", model: "lokal")
        first.photoInput = first.id.uuidString + ".image"
        first.imageReaderID = "første-læser"
        do {
            let db = try AgentTaskStore(path: url.path)
            try db.save(first)
        }
        first = try AgentTaskStore(path: url.path).load(first.id, owner: owner)
        XCTAssertEqual(first.imageReaderID, "første-læser")
        XCTAssertEqual(first.model, "lokal")
        try first.recordPhotoReading("Bagsiden. Kortnummer ulæseligt.", extra: nil)
        first.state = .needsHelp; first.message = "Vis et foto af nummeret."
        let original = first.context
        do {
            let db = try AgentTaskStore(path: url.path)
            try db.save(first)
            XCTAssertThrowsError(try db.revise(first.id, owner: UUID(), message: "Forsiden", expected: first, addingPhoto: extra))
            let selected = try db.revise(first.id, owner: owner, message: "Her er forsiden", expected: first,
                                         addingPhoto: extra, imageReaderID: "læser")
            XCTAssertEqual(selected.id, first.id); XCTAssertEqual(selected.owner, owner)
            XCTAssertEqual(selected.photoNames, [first.id.uuidString + ".image", first.extraPhotoName(extra)])
            XCTAssertEqual(selected.context, original); XCTAssertEqual(selected.unreadPhotoID, extra)
            XCTAssertThrowsError(try db.revise(first.id, owner: owner, message: "Dublet", expected: first, addingPhoto: extra))
        }
        let reopened = try AgentTaskStore(path: url.path)
        var task = try reopened.load(first.id, owner: owner)
        XCTAssertEqual(task.model, "lokal")
        XCTAssertEqual(task.imageReaderID, "læser")
        XCTAssertThrowsError(try task.recordPhotoReading("Forkert billedesvar", extra: UUID()))
        try task.recordPhotoReading("Forside. Nummer 018/100.", extra: extra)
        try reopened.save(task)
        XCTAssertNil(task.unreadPhotoID)
        XCTAssertTrue(task.context.hasPrefix(original))
        XCTAssertTrue(task.context.contains("Nummer 018/100."))
        XCTAssertThrowsError(try task.recordPhotoReading("Gentaget", extra: extra))
        XCTAssertEqual(try reopened.tasks(owner: owner).count, 1)
        XCTAssertThrowsError(try reopened.load(first.id, owner: UUID()))
        var unrelated = first; unrelated.state = .completed
        XCTAssertFalse(unrelated.awaitsAnotherPhoto)
        unrelated.state = .needsHelp; unrelated.cloudProvider = "Anden tjeneste"
        XCTAssertFalse(unrelated.awaitsAnotherPhoto)
    }

    func testPhotoFilesRecoverAnInterruptedImportAndRollbackOrFinishDeletion() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        var task = AgentRecord(owner: UUID(), goal: "Foto", model: "lokal")
        task.photoInput = task.id.uuidString + ".image"; task.extraPhotoIDs = [UUID()]
        let files = AgentPhotoFiles(root: directory)
        let photos = task.photoNames.map { directory.appendingPathComponent($0) }
        for photo in photos { try Data([1]).write(to: photo) }
        let old = photos[0], staged = old.deletingPathExtension().appendingPathExtension("deleting")
        try FileManager.default.moveItem(at: old, to: staged)
        let orphan = directory.appendingPathComponent(task.extraPhotoName(UUID()))
        try Data([2]).write(to: orphan)
        let unrelated = directory.appendingPathComponent("bevar.txt")
        try Data([3]).write(to: unrelated)
        try files.recover(retaining: [task])
        XCTAssertFalse(FileManager.default.fileExists(atPath: orphan.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: staged.path))
        XCTAssertThrowsError(try files.delete(task) { throw PhoneAgentError.active })
        for photo in photos { XCTAssertEqual(try Data(contentsOf: photo), Data([1])) }
        try files.delete(task) {}
        for photo in photos { XCTAssertFalse(FileManager.default.fileExists(atPath: photo.path)) }
        XCTAssertEqual(try Data(contentsOf: unrelated), Data([3]))
    }
    func testContentReviewRejectsWrongDraftBeforeWriteThenRepairs() async throws {
        let db = try AgentTaskStore(), loop = PhoneAgentLoop(store: db)
        var task = AgentRecord(owner: UUID(), goal: "Gem beløbet fra kilden", model: "local", context: "Beløbet er 100 DKK")
        task.requiresArtifact = true; try db.save(task)
        var turns = 0, writes = 0
        let result = try await loop.run(task.id, tools: [.init("document_create", "Gem", changesData: true)], model: { _,_ in
            turns += 1
            if turns <= 2 { return "{\"tool\":\"document_create\",\"input\":{\"title\":\"Beløb\",\"text\":\"\(turns == 1 ? "999" : "100") DKK\"}}" }
            let id = try db.load(task.id).receipts.last!.id
            return "{\"finish\":\"9999 DKK er gemt\",\"evidence\":[\"\(id)\"]}"
        }, review: { prompt,_ in
            prompt.contains("999 DKK") ? "{\"pass\":false,\"issue\":\"Source says 100 DKK, not 999\"}" : "{\"pass\":true,\"issue\":\"\"}"
        }, execute: { call,_ in writes += 1; return .init(call:call,output:"Saved 100 DKK",verified:true,changesData:true) })
        XCTAssertEqual(result.state,.completed); XCTAssertEqual(writes,1)
        XCTAssertEqual(result.reviewedResult,true); XCTAssertEqual(result.receipts.count,1)
        XCTAssertTrue(result.answer.contains("100 DKK"));XCTAssertFalse(result.answer.contains("9999"))
        XCTAssertTrue(result.calls.allSatisfy { !$0.input.contains("999") })
    }
    func testMalformedReviewCannotSaveOrFinish() async throws {
        let db = try AgentTaskStore(), loop = PhoneAgentLoop(store:db)
        let task = AgentRecord(owner:UUID(),goal:"Gem",model:"local");try db.save(task)
        let result = try await loop.run(task.id,tools:[.init("document_create","Gem",changesData:true)],model:{ _,_ in
            "{\"tool\":\"document_create\",\"input\":{\"title\":\"T\",\"text\":\"Data\"}}"
        },review:{ _,_ in "invalid" },execute:{ _,_ in XCTFail("Must not write");throw PhoneAgentError.missing })
        XCTAssertEqual(result.state,.paused);XCTAssertTrue(result.receipts.isEmpty)
        XCTAssertNotEqual(result.reviewedResult,true)
    }
    func testToolHistoryKeepsStructuredArgumentsWithoutDoubleEscaping() throws {
        var task = AgentRecord(owner:UUID(),goal:"Gem dokumentet",model:"local")
        let body = "Første linje\nKode skal bevare en bogstavelig \\n og C:\\temp\\fil.txt\n" + String(repeating:"Dokumentation. ",count:170)
        let data = try JSONSerialization.data(withJSONObject:["title":"Notat","text":body])
        let call = AgentCall(tool:"document_create",input:String(decoding:data,as:UTF8.self))
        task.calls=[call]; task.receipts=[.init(call:call,output:"Gemt",verified:true,changesData:true)]
        let reply = try XCTUnwrap(AgentModelExchange.recent(task).first?.reply)
        let decoded = try XCTUnwrap(JSONSerialization.jsonObject(with:Data(reply.utf8)) as? [String:Any])
        let input = try XCTUnwrap(decoded["input"] as? [String:String])
        XCTAssertEqual(input["text"],body)
        XCTAssertEqual(input["title"],"Notat")
        XCTAssertEqual(decoded["tool"] as? String,"document_create")
    }
    func testActualAssistantToolHistoryBelongsOnlyToCurrentRevision() throws {
        var task = AgentRecord(owner:UUID(),goal:"Gem",model:"local")
        let call = AgentCall(tool:"calculator",input:"100+200")
        task.calls=[call];task.receipts=[.init(call:call,output:"300",verified:true)]
        XCTAssertTrue(AgentModelExchange.recent(task).first?.reply.contains("100+200") == true)
        task.revisionReceiptStart=1
        XCTAssertTrue(AgentModelExchange.recent(task).isEmpty)
        XCTAssertEqual(AgentCalculator.calculate("{\"expression\":\"100+200\"}"),300)
    }
    func testDeletedDeliverableCannotBeCitedAsExistingEvidenceOrReplayedToModel() async throws {
        let db = try AgentTaskStore(), loop = PhoneAgentLoop(store: db)
        var task = AgentRecord(owner: UUID(), goal: "Gem resultatet", model: "local")
        let call = AgentCall(tool: "document_create", input: "{\"title\":\"Dokument\",\"text\":\"Fortrolig leverance\"}")
        task.calls = [call]; task.receipts = [.init(call:call,output:"Fortrolig leverance",verified:true,changesData:true)]
        task.requiresArtifact = true; task.deletedResults = [call.id]; task.state = .paused
        try db.save(task)
        XCTAssertTrue(AgentModelExchange.recent(task).isEmpty)
        XCTAssertFalse(PhoneAgentLoop.prompt(task, memories: "").contains("Fortrolig leverance"))
        let result = try await loop.run(task.id, tools: [], model: { _,_ in
            "{\"finish\":\"Filen findes\",\"evidence\":[\"\(call.id)\"]}"
        }, execute: { _,_ in XCTFail("No write was requested"); throw PhoneAgentError.missing }, limit: 2)
        XCTAssertNotEqual(result.state, .completed)
        XCTAssertFalse(result.resultsChecked)
    }
    func testRepeatedSuccessfulReadStopsWithoutRepeatingToolOrInventingCompletion() async throws {
        let store = try AgentTaskStore(), loop = PhoneAgentLoop(store: store)
        let task = AgentRecord(owner: UUID(), goal: "Undersøg og gem", model: "local")
        try store.save(task); var count = 0
        let result = try await loop.run(task.id, tools: [.init("read", "Læs")], model: { _,_ in
            "{\"tool\":\"read\",\"input\":\"same\"}"
        }, execute: { call,_ in count += 1; return .init(call:call,output:"Kilde",verified:true) })
        XCTAssertEqual(count, 1); XCTAssertEqual(result.state, .needsHelp)
        XCTAssertEqual(result.receipts.count, 1); XCTAssertTrue(result.answer.isEmpty)
        XCTAssertTrue(result.needsFreshPlanning == true)
        XCTAssertTrue(AgentModelExchange.recent(result).isEmpty)
        XCTAssertTrue(PhoneAgentLoop.prompt(result, memories: "").contains(result.receipts[0].id.uuidString))
    }
    func testSharedFilesBecomeEvidenceOnlyAfterTheirActualRangesWereRead() throws {
        let a = AgentSharedPassage(id: UUID(), name: "A.txt", text: "📦 A skriver Fil B.txt i sin egen tekst.")
        let b = AgentSharedPassage(id: UUID(), name: "B.txt", text: "B har en anden pris.")
        let context = a.text + String(repeating: " ", count: 2100) + b.text
        let db = try AgentTaskStore()
        var task = AgentRecord(owner: UUID(), goal: "Sammenlign", model: "local", context: context)
        task.indexSharedPassages([a, b], in: context)
        XCTAssertTrue(task.readSharedFiles.isEmpty)
        for offset in [0, 2000] {
            let call = AgentCall(tool: "source_read", input: String(offset))
            let receipt = AgentReceipt(call: call, output: try AgentSourceAccess.attachment(context, input: call.input), verified: true)
            task.calls.append(call); task.receipts.append(receipt)
            if offset == 0 { XCTAssertEqual(task.readSharedFiles.map(\.id), [a.id]) }
        }
        try db.save(task)
        let reopened = try db.load(task.id, owner: task.owner)
        XCTAssertEqual(Dictionary(uniqueKeysWithValues: reopened.readSharedFiles.map { ($0.id, $0.text) }), [a.id: a.text, b.id: b.text])
        task.deletedResults.insert(task.receipts[0].id)
        XCTAssertEqual(task.readSharedFiles.map(\.id), [b.id])
    }
    func testPauseAfterVerifiedWorkKeepsPartialVisibleWithoutALaterFailedTool() {
        var task = AgentRecord(owner: UUID(), goal: "Vurdér kortet og sammenlign min anden mulighed", model: "local")
        let sale = AgentCall(tool: "card_sales", input: "{}")
        task.receipts = [.init(call: sale, output: "Vurdering 126 DKK", verified: true)]
        task.state = .paused
        task.message = "Hvilket andet kort vil du sammenligne med?"
        XCTAssertTrue(task.chatResult.contains(task.message))
        XCTAssertTrue(task.chatResult.contains("126 DKK"))
        XCTAssertFalse(task.resultsChecked)
        task.deletedResults.insert(sale.id)
        XCTAssertEqual(task.chatResult, task.message)
    }

    func testFailedReadHasNoCompletedStatusAndCanResumeWithVerifiedPartial() async throws {
        let store = try AgentTaskStore(), loop = PhoneAgentLoop(store: store)
        let task = AgentRecord(owner: UUID(), goal: "Kontrollér prisen og transporten", model: "local")
        try store.save(task)
        let tools: [AgentToolSpec] = [.init("calculator", "Regn"), .init("read", "Læs")]
        var reads = 0
        let paused = try await loop.run(task.id, tools: tools, model: { prompt, _ in
            let current = try store.load(task.id)
            if current.receipts.isEmpty { return #"{"tool":"calculator","input":"9*10"}"# }
            if current.receipts.last?.verified == false {
                XCTAssertFalse(prompt.contains("Latest completed step: read"))
                XCTAssertTrue(AgentModelExchange.recent(current).isEmpty)
            }
            return #"{"tool":"read","input":"fragt"}"#
        }, execute: { call, _ in
            if call.tool == "read" { reads += 1; throw PhoneAgentError.invalid("Kilden er utilgængelig") }
            return .init(call: call, output: "90 DKK", verified: true)
        })
        XCTAssertEqual(reads, 1)
        XCTAssertEqual(paused.state, .needsHelp)
        let saved = try store.load(task.id, owner: task.owner)
        XCTAssertTrue(saved.chatResult.contains("90 DKK")); XCTAssertTrue(saved.chatResult.contains("utilgængelig"))
        var redacted = saved
        redacted.deletedResults = [saved.receipts[0].id]
        XCTAssertFalse(redacted.chatResult.contains("90 DKK"))
        let resumed = try await loop.run(task.id, tools: tools, model: { _, _ in
            let current = try store.load(task.id)
            guard let fresh = current.receipts.last, fresh.verified else { return #"{"tool":"read","input":"fragt"}"# }
            return "{\"finish\":\"Fragt 10 DKK\",\"evidence\":[\"\(fresh.id)\"]}"
        }, execute: { call, _ in
            reads += 1; return .init(call: call, output: "Fragt 10 DKK", verified: true)
        })
        XCTAssertEqual(resumed.id, paused.id); XCTAssertEqual(resumed.state, .completed); XCTAssertEqual(reads, 2)
    }
    func testRenamingAnAlreadySavedDocumentDoesNotCreateDuplicateInSameRevision() async throws {
        let db = try AgentTaskStore(), loop = PhoneAgentLoop(store: db)
        let task = AgentRecord(owner: UUID(), goal: "Gem en besked", model: "local")
        try db.save(task); var turns = 0, writes = 0
        let result = try await loop.run(task.id, tools: [.init("document_create", "Gem", changesData: true)], model: { _,_ in
            turns += 1
            if turns <= 2 { return "{\"tool\":\"document_create\",\"input\":{\"title\":\"Titel \(turns)\",\"text\":\"Samme besked\"}}" }
            let saved = try db.load(task.id)
            XCTAssertTrue(saved.needsFreshPlanning == true)
            return "{\"finish\":\"Gemt\",\"evidence\":[\"\(saved.receipts[0].id)\"]}"
        }, execute: { call,_ in writes += 1; return .init(call:call,output:"Genlæst",verified:true,changesData:true) })
        XCTAssertEqual(result.state, .completed); XCTAssertEqual(writes, 1)
        XCTAssertEqual(result.calls.count, 1); XCTAssertTrue(result.answer.contains("Titel 1"))
    }
    func testLibraryDeletionReconcilesOnlyOwnedInactiveFileResultsAndRecordsOneEvent() throws {
        let db = try AgentTaskStore(), owner = UUID(), other = UUID()
        let file = AgentCall(tool:"document_create",input:"{\"title\":\"A\",\"text\":\"Data\"}")
        let calendar = AgentCall(tool:"calendar_create",input:"calendar")
        var task = AgentRecord(owner:owner,goal:"Gem",model:"local")
        task.state = .completed; task.answer = "Historisk svar"
        task.calls = [file, calendar]
        task.receipts = [.init(call:file,output:"Gemt",verified:true,changesData:true), .init(call:calendar,output:"Aftale",verified:true,changesData:true)]
        var foreign = AgentRecord(owner:other,goal:"Gem",model:"local")
        foreign.state = .completed; foreign.calls = [file]; foreign.receipts = [task.receipts[0]]
        try db.save(task); try db.save(foreign)
        try db.reconcileWorkspaceResults(owner:owner,existingFileIDs:[] as Set<UUID>,activeTaskIDs:[task.id])
        XCTAssertTrue(try db.load(task.id).deletedResults.isEmpty)
        try db.reconcileWorkspaceResults(owner:owner,existingFileIDs:[file.id])
        XCTAssertTrue(try db.events(task.id).isEmpty)
        try db.reconcileWorkspaceResults(owner:owner,existingFileIDs:[])
        let after = try db.load(task.id)
        XCTAssertEqual(after.deletedResults,[file.id]); XCTAssertEqual(after.answer,"Historisk svar")
        XCTAssertFalse(after.resultsChecked); XCTAssertTrue(try db.load(foreign.id).deletedResults.isEmpty)
        try db.reconcileWorkspaceResults(owner:owner,existingFileIDs:[])
        XCTAssertEqual(try db.events(task.id).count,1)
        XCTAssertEqual(try db.events(task.id).first?.snapshot?.deletedResults,[file.id])
    }
    func testRepeatedDocumentWriteStopsEarlyAndKeepsSingleUnfinishedDeliverable() async throws {
        let db = try AgentTaskStore(), loop = PhoneAgentLoop(store:db)
        let task = AgentRecord(owner:UUID(),goal:"Gem beskeden",model:"local")
        try db.save(task); var turns = 0, writes = 0
        let result = try await loop.run(task.id,tools:[.init("document_create","Gem",changesData:true)],model:{ _,_ in
            turns += 1
            return "{\"tool\":\"document_create\",\"input\":{\"title\":\"Titel \(turns)\",\"text\":\"Samme leverance\"}}"
        },execute:{call,_ in writes += 1; return .init(call:call,output:"Genlæst",verified:true,changesData:true)})
        XCTAssertEqual(writes,1); XCTAssertEqual(turns,4); XCTAssertEqual(result.state,.needsHelp)
        XCTAssertEqual(result.receipts.count,1); XCTAssertFalse(result.resultsChecked)
        XCTAssertTrue(result.answer.isEmpty); XCTAssertTrue(result.needsFreshPlanning == true)
    }
    func testDeletedDocumentCanBeRecreatedAndNewRevisionCanSaveSameText() async throws {
        for deleted in [false, true] {
            let db = try AgentTaskStore(), loop = PhoneAgentLoop(store: db)
            var task = AgentRecord(owner: UUID(), goal: "Gem beskeden", model: "local")
            let old = AgentCall(tool:"document_create",input:"{\"title\":\"Besked\",\"text\":\"Data\"}")
            task.calls = [old]; task.receipts = [.init(call:old,output:"Genlæst",verified:true,changesData:true)]
            task.state = .completed; task.requiresArtifact = true
            if deleted { task.deletedResults = [old.id] }
            try db.save(task)
            if deleted { task.state = .paused; try db.save(task) }
            else { _ = try db.revise(task.id,owner:task.owner,message:"Gem endnu en version med præcis samme tekst") }
            var turns = 0, writes = 0
            let result = try await loop.run(task.id, tools: [.init("document_create", "Gem", changesData: true)], model: { _,_ in
                turns += 1
                if turns == 1 { return "{\"tool\":\"document_create\",\"input\":{\"title\":\"Besked\",\"text\":\"Data\"}}" }
                let saved = try db.load(task.id)
                return "{\"finish\":\"Gemt\",\"evidence\":[\"\(saved.receipts.last!.id)\"]}"
            }, execute: { call,_ in
                XCTAssertNotEqual(call.id, old.id); writes += 1
                return .init(call:call,output:"Genlæst",verified:true,changesData:true)
            })
            XCTAssertEqual(result.state, .completed); XCTAssertEqual(writes, 1)
            XCTAssertEqual(result.receipts.count, 2); XCTAssertEqual(result.deletedResults.contains(old.id), deleted)
        }
    }
    func testReopenedRevisionPreservesOwnerIDReceiptsAndOldArtifacts() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:root) }
        let path = root.appendingPathComponent("task.db").path
        let store = try AgentTaskStore(path:path), owner = UUID()
        var task = AgentRecord(owner:owner,goal:"Sammenlign og gem anbefalingen",model:"local",context:"A og B")
        let call = AgentCall(tool:"document_create",input:"version 1")
        task.calls=[call];task.receipts=[.init(call:call,output:"A er bedst",verified:true,changesData:true)]
        task.state = .completed;task.answer="A er bedst";task.requiresArtifact=true
        try store.save(task)
        let reopened = try AgentTaskStore(path:path)
        let revised = try reopened.revise(task.id,owner:owner,message:"A har 200 DKK ekstra i gebyr; ret anbefalingen")
        XCTAssertEqual(revised.id,task.id);XCTAssertEqual(revised.owner,owner)
        XCTAssertEqual(revised.receipts,task.receipts);XCTAssertEqual(revised.previousAnswer,"A er bedst")
        XCTAssertEqual(revised.revision,1);XCTAssertTrue(revised.answer.isEmpty)
        XCTAssertEqual(try reopened.tasks().count,1)
        XCTAssertThrowsError(try reopened.revise(task.id,owner:UUID(),message:"Ret"))
        let loop = PhoneAgentLoop(store:reopened)
        let result = try await loop.run(task.id,tools:[],model:{ _,_ in
            "{\"finish\":\"Rettet\",\"evidence\":[\"\(call.id)\"]}"
        },execute:{ _,_ in throw PhoneAgentError.missing },limit:2)
        XCTAssertNotEqual(result.state,.completed)
    }
    func testUnknownWriteReconcilesSameIDWithoutRepeatingEffect() async throws {
        let store = try AgentTaskStore(),loop = PhoneAgentLoop(store:store)
        let task = AgentRecord(owner:UUID(),goal:"Gem dokumentet",model:"local")
        try store.save(task);var turns=0,effects=0;var written=Set<UUID>()
        let model:PhoneAgentLoop.Model={ _,_ in
            turns += 1
            if turns == 1 { return "{\"tool\":\"document_create\",\"input\":{\"title\":\"T\",\"text\":\"Data\"}}" }
            let id=try store.load(task.id).receipts[0].id
            return "{\"finish\":\"Gemt\",\"evidence\":[\"\(id)\"]}"
        }
        let execute:PhoneAgentLoop.Execute={call,_ in
            if written.insert(call.id).inserted { effects += 1;return .init(call:call,output:"ukendt",verified:false,changesData:true) }
            return .init(call:call,output:"genlæst",verified:true,changesData:true)
        }
        let first = try await loop.run(task.id,tools:[.init("document_create","Gem",changesData:true)],model:model,execute:execute)
        XCTAssertEqual(first.state,.needsHelp);XCTAssertTrue(first.executing)
        XCTAssertThrowsError(try store.revise(task.id,owner:task.owner,message:"Lav om"))
        let done = try await loop.run(task.id,tools:[.init("document_create","Gem",changesData:true)],model:model,execute:execute)
        XCTAssertEqual(done.state,.completed);XCTAssertEqual(effects,1);XCTAssertEqual(done.receipts.count,1)
    }
    func testCorrectionInvalidatesApprovalAndInspectionCannotWrite() async throws {
        let store = try AgentTaskStore(),loop = PhoneAgentLoop(store:store)
        var task=AgentRecord(owner:UUID(),goal:"Gem fil",model:"local")
        let call=AgentCall(tool:"write",input:"old");task.pending=call;task.approved=call.id;task.state = .awaitingApproval
        try store.save(task)
        let changed=try store.revise(task.id,owner:task.owner,message:"Brug en anden dato")
        XCTAssertNil(changed.approved);XCTAssertNil(changed.pending)
        XCTAssertThrowsError(try loop.approve(task.id,callID:call.id))
        _ = try store.revise(task.id,owner:task.owner,message:"Hvor ligger filen?",inspection:true)
        var effects=0
        let result=try await loop.run(task.id,tools:[.init("write","Gem",changesData:true)],model:{ _,_ in "{\"tool\":\"write\",\"input\":\"x\"}" },execute:{call,_ in effects += 1;return .init(call:call,output:"x",verified:true,changesData:true)},limit:2)
        XCTAssertEqual(effects,0);XCTAssertNotEqual(result.state,.completed)
    }
    func testContinuationParserAndCalculatorMatchAppContract() async throws {
        XCTAssertEqual(try AgentContinuation.parse("{\"relation\":\"revise\"}"),.revise)
        XCTAssertThrowsError(try AgentContinuation.parse("{\"relation\":\"delete-all\"}"))
        XCTAssertThrowsError(try AgentContinuation.parse(#"{"relation":"revise","tool":"send_mail"}"#))
        XCTAssertThrowsError(try AgentContinuation.parse(#"{"relation":"inspect","edit":"change"}"#))
        XCTAssertEqual(try AgentContinuation.parse(#"{"relation":"inspect","edit":null}"#), .inspect)
        XCTAssertEqual(AgentCalculator.calculate("1000*7.46+40"),7500)
        XCTAssertEqual(AgentCalculator.calculate("1000*7.46+40+200"),7700)
        XCTAssertNil(AgentCalculator.calculate("1/0"))
    }
    func testStructuredArgumentsAndStringArgumentsHaveSameWriteIdentity() async throws {
        let store=try AgentTaskStore(),loop=PhoneAgentLoop(store:store)
        let task=AgentRecord(owner:UUID(),goal:"Gem dokument",model:"real-style")
        try store.save(task);var turn=0,writes=0
        let result=try await loop.run(task.id,tools:[.init("document_create","Gem",changesData:true)],model:{ _,_ in
            turn += 1
            if turn == 1 { return "{\"tool\":\"document_create\",\"input\":{\"title\":\"A\",\"text\":\"B\"}}" }
            if turn == 2 {
                let nested = String(decoding: try JSONSerialization.data(withJSONObject: ["text":"B", "title":"A"], options: .prettyPrinted), as: UTF8.self)
                return String(decoding: try JSONSerialization.data(withJSONObject: ["tool":"document_create", "input":nested]), as: UTF8.self)
            }
            let id=try store.load(task.id).receipts[0].id
            return "{\"finish\":\"Gemt\",\"evidence\":[\"\(id)\"]}"
        },execute:{call,_ in
            writes += 1
            let fields=try JSONDecoder().decode([String:String].self,from:Data(call.input.utf8))
            XCTAssertEqual(fields["title"],"A");XCTAssertEqual(fields["text"],"B")
            return .init(call:call,output:"Gemt",verified:true,changesData:true)
        })
        XCTAssertEqual(result.state,.completed);XCTAssertEqual(writes,1)
    }
    func testVillageProjectionKeepsRunningOwnerAheadOfNewQueuedTask() async throws {
        let owner=UUID()
        var running=AgentRecord(owner:owner,goal:"Faktisk arbejde",model:"local");running.state = .running
        var queued=AgentRecord(owner:owner,goal:"Senere",model:"local");queued.state = .queued;queued.updated=running.updated.addingTimeInterval(10)
        let foreign=AgentRecord(owner:UUID(),goal:"Faktisk arbejde",model:"local")
        XCTAssertEqual(AgentWorkProjection.latest(owner:owner,tasks:[queued,foreign,running])?.id,running.id)
    }

}
