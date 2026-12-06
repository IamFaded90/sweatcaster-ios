import Foundation
import XCTest
@testable import PhoneAgentCore

final class RevisionEditingTests: XCTestCase {
    private func patch(_ before: String, _ after: String) throws -> String {
        String(decoding: try JSONSerialization.data(withJSONObject: ["edits": [["before":before, "after":after]]]), as: UTF8.self)
    }

    func testNarrowEditPreservesIndependentTermsAndRejectsWrongFieldOrPartialTime() throws {
        let text = "Ses torsdag kl. 16.30 ved port C. Gå ikke ind, før jeg ringer."
        let request = "Jeg kan først 14.15. Ret kun tiden."
        func edit(_ before: String, _ after: String, source: String? = nil) throws -> String {
            try AgentRevisionEdit.apply(patch(before,after), source:source ?? text, request:request, kind:.change)
        }
        XCTAssertEqual(try edit("16.30", "14:15"), "Ses torsdag kl. 14:15 ved port C. Gå ikke ind, før jeg ringer.")
        for (old,new) in [("ikke","14.15"),("C","14.15"),("16","14"),("C","C 14.15"),("16.30","14.15 uden tilladelse")] {
            XCTAssertThrowsError(try edit(old,new))
        }
        XCTAssertThrowsError(try edit("16.30","14.15",source:text+" Kontoret lukker 19:00."))
        let both = "Gør den ikke kortere. Ret kun dagen fra torsdag til fredag."
        // The authorized literal change wins even when the model chooses a prohibited one.
        XCTAssertEqual(try AgentRevisionEdit.apply(patch("ikke","kortere"),source:text,request:both,kind:.change),text.replacingOccurrences(of:"torsdag",with:"fredag"))
        XCTAssertEqual(try AgentRevisionEdit.apply(patch("torsdag","fredag"),source:text,request:both,kind:.change),text.replacingOccurrences(of:"torsdag",with:"fredag"))
        XCTAssertThrowsError(try AgentRevisionEdit.apply(patch("Slut torsdag","Slut fredag"),source:"Start torsdag. Slut torsdag.",request:"Skift kun start fra torsdag til fredag.",kind:.change))
    }

    func testLiteralDirectionsAndNegativeClausesCannotTouchUnrelatedFields() throws {
        let body = "Materiale: papir. Farve: okker. Del aldrig bilaget."
        let request = "En lille justering: Farven bliver oliven i stedet for okker. Alt andet skal stå."
        XCTAssertEqual(AgentRevisionEdit.direct(source:body,request:request,kind:.change),
                       "Materiale: papir. Farve: oliven. Del aldrig bilaget.")
        let mixed = "Skift ikke materiale fra papir til glas, men skift farven fra okker til oliven."
        XCTAssertEqual(try AgentRevisionEdit.apply(patch("papir","glas"),source:body,request:mixed,kind:.change),
                       "Materiale: papir. Farve: oliven. Del aldrig bilaget.")
        XCTAssertThrowsError(try AgentRevisionEdit.apply(patch("papir","glas"),source:body,request:"Skift ikke materiale fra papir til glas.",kind:.change))
        XCTAssertThrowsError(try AgentRevisionEdit.apply(patch("okker","oliven"),source:body,request:"Farven bliver ikke oliven i stedet for okker.",kind:.change))
        XCTAssertEqual(AgentRevisionEdit.direct(source:"Vælg mørk okker.",request:"Skift fra «mørk okker» til «lys oliven».",kind:.change),"Vælg lys oliven.")
        XCTAssertNil(AgentRevisionEdit.direct(source:"Toget går mandag.",request:"Kurset varer fra mandag til fredag. Ret kun klokkeslættet.",kind:.change))
        XCTAssertNil(AgentRevisionEdit.direct(source:"Vælg okker og okker.",request:request,kind:.change))
    }

    func testShortenPreservesConditionsAndDoesNotCountBlankLineRemovalAsEditing() throws {
        let txt = "På nuværende tidspunkt kræves to kontroller.\n\nSend ikke rapporten før mit ja."
        let result = try AgentRevisionEdit.apply(patch("ikke",""), source:txt,request:"Bevar kravene og gør det kortere",kind:.shorten)
        XCTAssertTrue(result.contains("Send ikke rapporten før mit ja"))
        XCTAssertTrue(result.count < txt.count)
        XCTAssertFalse(result.contains("På nuværende tidspunkt"))
        XCTAssertThrowsError(try AgentRevisionEdit.apply("{}",source:"Bliv hjemme.\n\nVent på mig.",request:"Kortere",kind:.shorten))
        XCTAssertThrowsError(try AgentRevisionEdit.apply("{}",source:"Vent på mit ja.\nMed venlig hilsen,\nSam",request:"Kortere",kind:.shorten))
        let mail = "Jeg beder dig om at ringe til mig før ændringen.\n> På nuværende tidspunkt skal vi vente.\nMed venlig hilsen,\nSam"
        let compressed = try AgentRevisionEdit.apply("{}",source:mail,request:"Gør den kortere",kind:.shorten)
        XCTAssertEqual(compressed,"Vil du ringe til mig før ændringen?\n> På nuværende tidspunkt skal vi vente.\nMvh.\nSam")
    }

    func testAddedPropositionKeepsNegationAndOutOfBandSaveRequestOutOfMessage() throws {
        let original = "Hej Kim,\nVi mødes tirsdag.\n\nMvh.\nAnna"
        let request = "Gør det også tydeligt, at en reservation ikke er betalt. Gem den rettede besked."
        let changed = try AgentRevisionEdit.apply("{}",source:original,request:request,kind:.change)
        XCTAssertEqual(changed, "Hej Kim,\nVi mødes tirsdag.\n\nBemærk, at en reservation ikke er betalt.\n\nMvh.\nAnna")
        XCTAssertThrowsError(try AgentRevisionEdit.apply("{}",source:original,request:"Tilføj ikke at den er betalt.",kind:.change))
    }

    func testExplicitSingleFieldWinsOverWrongStyleAndCannotRemoveWeekday() throws {
        var initial = AgentRecord(owner:UUID(),goal:"Skriv en besked",model:"local")
        initial.state = .completed
        initial.answer = "Vi ses torsdag kl. 16.30 ved port C."
        let request = "Jeg kan klokken 14.15 i stedet. Ret kun klokkeslættet i beskeden."
        let revision = try AgentContinuation.revised(initial,owner:initial.owner,message:request,edit:.shorten)
        XCTAssertEqual(revision.editKind,.change)
        let patchRemovingDay = try patch("torsdag kl. 16.30", "kl. 14.15")
        let result = try AgentRevisionEdit.apply(patchRemovingDay,source:initial.answer,request:request,kind:.change)
        XCTAssertEqual(result,"Vi ses torsdag kl. 14.15 ved port C.")
        XCTAssertEqual(AgentRevisionEdit.Kind.inferred(from:"Gør den ikke kortere. Ret kun datoen fra torsdag til fredag."),.change)
        XCTAssertNil(AgentRevisionEdit.Kind.inferred(from:"Hun skrev «gør den kortere». Hvad betyder det?"))
        XCTAssertThrowsError(try AgentRevisionEdit.apply("{}",source:"På nuværende tidspunkt er svaret fredag.",request:"Gør den ikke kortere.",kind:.shorten))
    }

    @MainActor func testExactEditOfLongDocumentResumesFromReadbackWithOnlyOneNewVersion() async throws {
        let db = try AgentTaskStore()
        var old = AgentRecord(owner:UUID(),goal:"Gem aftalen",model:"local")
        let body = String(repeating:"De øvrige vilkår står fast. ",count:440) + "Vi ses klokken 18:20."
        let original = AgentCall(tool:"document_create",input:try AgentDocumentInput.canonical(body,fallbackTitle:"Aftale"))
        old.calls = [original]; old.deliveredDocumentID = original.id
        old.receipts = [.init(call:original,output:"Læst tilbage",verified:true,changesData:true)]
        old.answer = AgentRevisionEdit.documentAnswer(try AgentDocumentInput.decode(original.input))
        old.state = .completed; old.requiresArtifact = true; try db.save(old)
        let revision = try db.revise(old.id,owner:old.owner,message:"Ret kun klokkeslættet til klokken 19:45. Gem den.")
        let loop = PhoneAgentLoop(store:db), spec = AgentToolSpec("document_create","Gem",changesData:true)
        var writes = 0
        let writer: PhoneAgentLoop.Execute = { call,_ in
            writes += 1
            XCTAssertEqual(try AgentDocumentInput.decode(call.input).text,body.replacingOccurrences(of:"18:20",with:"19:45"))
            return .init(call:call,output:"Læst tilbage",verified:true,changesData:true)
        }
        let unused: PhoneAgentLoop.Model = { _,_ in XCTFail("No need to send the full long file to the model"); throw PhoneAgentError.missing }
        let saved = try await loop.run(revision.id,tools:[spec],model:unused,execute:writer,limit:1)
        XCTAssertEqual(saved.state,.paused); XCTAssertEqual(saved.currentReceipts.count,1)
        let done = try await loop.run(revision.id,tools:[spec],model:unused,execute:writer)
        XCTAssertEqual(done.state,.completed); XCTAssertEqual(writes,1)
        XCTAssertNotEqual(done.deliveredDocumentID,original.id)
    }

    @MainActor func testChatRevisionAfterReopenPatchesPastOld500CharacterCutoffWithoutToolWrites() async throws {
        let db = try AgentTaskStore()
        var old = AgentRecord(owner:UUID(),goal:"Lav et udkast",model:"local")
        let prefix = String(repeating:"De øvrige vilkår står fast. ",count:35)
        old.answer = prefix + "Mødedagen er torsdag."; old.state = .completed
        try db.save(old)
        let new = try db.revise(old.id,owner:old.owner,message:"Ret kun dagen til fredag.")
        let result = try await PhoneAgentLoop(store:db).run(new.id,tools:[],model:{ prompt,_ in
            XCTAssertTrue(prompt.contains(old.answer)); return try self.patch("torsdag","fredag")
        },execute:{ _,_ in XCTFail("No writes requested"); throw PhoneAgentError.missing })
        XCTAssertEqual(result.state,.completed); XCTAssertEqual(result.id,old.id)
        XCTAssertEqual(result.answer,prefix+"Mødedagen er fredag.")
        XCTAssertFalse(result.resultsChecked)
    }

    func testDocumentRevisionUsesDeliveredReceiptNotPartialDraftAndDeletionBlocksEditing() throws {
        let approved = AgentCall(tool:"document_create",input:#"{"title":"Titel","text":"Den leverede tekst."}"#)
        let other = AgentCall(tool:"document_create",input:#"{"title":"Titel","text":"Ikke afleveret."}"#)
        var task = AgentRecord(owner:UUID(),goal:"Gem",model:"local")
        task.calls = [approved,other]
        task.receipts = task.calls.map { .init(call:$0,output:"Læst tilbage",verified:true,changesData:true) }
        task.deliveredDocumentID = approved.id; task.previousAnswer = "Titel\n\nDen leverede tekst."
        XCTAssertEqual(try AgentRevisionEdit.source(task).text,"Den leverede tekst.")
        task.deletedResults = [approved.id]
        XCTAssertThrowsError(try AgentRevisionEdit.source(task))
        XCTAssertThrowsError(try AgentRevisionEdit.prompt(.init(title:nil,text:String(repeating:"x",count:10_000)),request:"Kortere",kind:.shorten))
    }
}
