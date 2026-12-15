import Foundation
import XCTest
@testable import PhoneAgentCore

final class RevisionBindingTests: XCTestCase {
    private func edit(_ text: String, _ request: String, _ before: String, _ after: String) throws -> String {
        let payload = try JSONSerialization.data(withJSONObject: ["edits": [["before": before, "after": after]]])
        return try AgentRevisionEdit.apply(String(decoding: payload, as: UTF8.self), source: text, request: request, kind: .change)
    }

    func testNamesAndLiteralOperandsKeepRemainderExact() throws {
        let text = "Kasper har et gavekort XT-306. Mød ikke op før kl. 12.30."
        XCTAssertEqual(try edit(text, "Erstat navnet Kasper med Selma. Bevar resten ordret og gem en ny version.",
                                "Kasper", "Selma"), "Selma har et gavekort XT-306. Mød ikke op før kl. 12.30.")
        XCTAssertEqual(try edit(text, "Byt XT-306 ud med XT-503. Gem igen.", "XT-306", "XT-503"),
                       "Kasper har et gavekort XT-503. Mød ikke op før kl. 12.30.")
        XCTAssertEqual(try edit(text, "Udskift kun gavekort med rabatkort og gem.", "gavekort", "rabatkort"),
                       "Kasper har et rabatkort XT-306. Mød ikke op før kl. 12.30.")
        XCTAssertEqual(try edit("Nu er det række 44.", "Det er række 29 i stedet for 44. Alt andet som før. Gem.",
                                "44", "29"), "Nu er det række 29.")
        XCTAssertEqual(try edit(text, "Nu er det Ib i stedet for Kasper. Behold dagen fra sidste rettelse. Gem igen.",
                                "Kasper", "Ib"), "Ib har et gavekort XT-306. Mød ikke op før kl. 12.30.")
        XCTAssertEqual(try edit(text, "Gem igen med tiden 12.03 i stedet for 12.30.", "12.30","12.03"),
                       "Kasper har et gavekort XT-306. Mød ikke op før kl. 12.03.")
        XCTAssertThrowsError(try edit("Beløb 12.30.", "Gem igen med tiden 12.03 i stedet for 12.30.", "12.30","12.03"))
    }

    func testCodeMustBeCompleteUniqueAndMatchRequestedFamily() throws {
        let text = "Afhent ved GZ-743 kl. 18.00."
        XCTAssertEqual(try edit(text, "Der skal stå GZ-738 i stedet.", "GZ-743", "GZ-738"), "Afhent ved GZ-738 kl. 18.00.")
        XCTAssertEqual(try edit("Mød os ved D31.", "Det korrekte rumnummer er D38.", "D31", "D38"), "Mød os ved D38.")
        XCTAssertThrowsError(try edit(text, "Der skal stå GT-738 i stedet.", "GZ-743", "GT-738"))
        XCTAssertThrowsError(try edit("Ordrenummer AB77.", "Ret kun kundenummeret til AB88.", "AB77", "AB88"))
        XCTAssertThrowsError(try edit(text, "Ret kun farven til GZ-738.", "GZ-743", "GZ-738"))
        XCTAssertThrowsError(try edit(text, "Ret kun tid til GZ-738.", "GZ-743", "GZ-738"))
        XCTAssertThrowsError(try edit(text, "Byt 743 ud med 738.", "743", "738"))
        XCTAssertThrowsError(try edit(text + " Eller ved GZ-888.", "Der skal stå GZ-738 i stedet.", "GZ-743", "GZ-738"))
        XCTAssertThrowsError(try edit(text, "Der skal stå GZ-738 i stedet.", "GZ-743", "GZ-783"))
    }

    func testScopeOfProposedValues() throws {
        let text = "Der ligger en rød hat og en blå taske i hallen."
        let request = "Ret kun farven på tasken til sort. Bevar resten ordret og gem en ny version."
        XCTAssertEqual(try edit(text, request, "blå taske", "sort taske"), "Der ligger en rød hat og en sort taske i hallen.")
        XCTAssertThrowsError(try edit(text, request, "rød", "sort"))
        XCTAssertThrowsError(try edit(text + " En gul taske ligger ude.", request, "blå", "sort"))
        XCTAssertThrowsError(try edit(text, request, "blå taske", "sort jakke"))
        let boxes = "En æske rummer 37 clips og 42 ark."
        let count = "Der er 41 clips i en æske. Ret kun antallet."
        XCTAssertEqual(try edit(boxes, count, "37", "41"), "En æske rummer 41 clips og 42 ark.")
        XCTAssertThrowsError(try edit(boxes, count, "42", "41"))
        XCTAssertThrowsError(try edit(boxes, "Der er 41 clips i en kasse. Ret kun antallet.", "37", "41"))
        XCTAssertThrowsError(try edit(boxes + " Se også min kasse.", "Der er 41 clips i en kasse. Ret kun antallet.", "37", "41"))
        XCTAssertThrowsError(try edit(boxes + " Reserven har 21 clips.", count, "37", "41"))
        let album = "Albummet med Uffe blev optaget i Finland."
        let country = "Det var Italien, der skal stå som land."
        XCTAssertEqual(try edit(album, country, "Finland", "Italien"), "Albummet med Uffe blev optaget i Italien.")
        XCTAssertThrowsError(try edit(album, country, "Uffe", "Italien"))
        XCTAssertThrowsError(try edit("Jordan står ved døren.", country, "Jordan", "Italien"))
        XCTAssertThrowsError(try edit(album + " Næste stop er Sverige.", country, "Finland", "Italien"))
        XCTAssertEqual(try edit("Gruppe Omega skal mødes med Ada.", "Gruppen hedder nu Delta.", "Omega", "Delta"),
                       "Gruppe Delta skal mødes med Ada.")
        XCTAssertThrowsError(try edit("Gruppe Omega skal mødes med Ada.", "Gruppen hedder nu Delta.", "Ada", "Delta"))
    }

    func testNoPermissionFromNegationsOtherActionsOrDuplicates() throws {
        let text = "Vælg RO-334 til Lea på tirsdag."
        for request in ["Byt ikke RO-334 ud med RO-345.", "Byt RO-334 ud med RO-345 hvis lageret er åbent.",
                        "Forklar «Byt RO-334 ud med RO-345».", "Byt RO-334 ud med RO-345 og køb nu.",
                        "Byt RO-334 ud med RO-345 eller RO-355."] {
            XCTAssertThrowsError(try edit(text, request, "RO-334", "RO-345"), request)
        }
        XCTAssertThrowsError(try edit(text + " Giv Lea svar.", "Erstat navnet Lea med Liv.", "til Lea", "til Liv"))
        XCTAssertThrowsError(try edit("Vælg felt 7.", "Det er rum 9 i stedet for 7.", "7", "9"))
    }

    func testShortcutOnlyRecognisesVerifiedCurrentDocument() throws {
        let call = AgentCall(tool:"document_create",input:#"{"title":"Seddel","text":"Husk et grønt bånd."}"#)
        var task = AgentRecord(owner:UUID(),goal:"Gem min tekst",model:"local")
        task.state = .completed
        task.calls = [call]
        task.receipts = [.init(call:call,output:"Læst tilbage",verified:true,changesData:true)]
        task.deliveredDocumentID = call.id
        task.answer = "Seddel\n\nHusk et grønt bånd."
        let message = "Udskift kun grønt med blåt og gem."
        func decide(_ shared: Bool = false) -> AgentContinuation.Decision? {
            AgentContinuation.explicitDocumentEdit(message, previous: task, hasSharedMaterial: shared)
        }
        XCTAssertEqual(decide()?.edit, .change)
        XCTAssertNil(decide(true))
        XCTAssertThrowsError(try AgentContinuation.revised(task, owner: UUID(), message: message, edit: .change))
        task.deletedResults = [call.id]
        XCTAssertNil(decide())
        task.deletedResults = []
        task.receipts = []
        XCTAssertNil(decide())
    }
}
