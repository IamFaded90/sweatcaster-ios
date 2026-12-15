import Foundation
import XCTest
@testable import PhoneAgentCore

final class RevisionSequenceTests: XCTestCase {
    func testEachLiteralEditUsesOnlyTheLastVerifiedBody() throws {
        var task = AgentRecord(owner: UUID(), goal: "Gem mit opslag.", model: "local")
        var body = "Vera åbner torsdag kl. 13.45 med 64 gæster.\nBevar denne linje."
        let changes = [
            ("Ret kun torsdag til lørdag. Gem den nye version.", "torsdag", "lørdag"),
            ("Skift kun 13.45 ud med 10.15. Gem resten uændret.", "13.45", "10.15"),
            ("Der skal stå Agnes i stedet for Vera. Gem teksten i samme fil som en ny version.", "Vera", "Agnes"),
            ("Ændr blot 64 til 72 og gem som en ny version.", "64", "72"),
            ("Ret kun lørdag til torsdag.", "lørdag", "torsdag")
        ]
        for (request, old, new) in changes {
            let input = try JSONEncoder().encode(["title": "Opslag", "text": body])
            let call = AgentCall(tool: "document_create", input: String(decoding: input, as: UTF8.self))
            task.state = .completed
            task.calls.append(call)
            task.receipts.append(.init(call: call, output: "Genlæst", verified: true, changesData: true))
            task.deliveredDocumentID = call.id
            task.answer = "Opslag\n\n" + body
            let decision = AgentContinuation.explicitDocumentEdit(request, previous: task, hasSharedMaterial: false)
            XCTAssertEqual(decision?.edit, .change, request)
            XCTAssertNil(AgentContinuation.explicitDocumentEdit(request, previous: task, hasSharedMaterial: true))
            let expected = body.replacingOccurrences(of: old, with: new)
            let actual = AgentRevisionEdit.direct(source: body, request: request, kind: .change)
            XCTAssertEqual(actual, expected, request)
            body = try XCTUnwrap(actual)
        }
        XCTAssertEqual(body, "Agnes åbner torsdag kl. 10.15 med 72 gæster.\nBevar denne linje.")
    }

    func testNoShortcutForFieldNamesAmbiguityOrAdditionalActions() {
        let source = "Tiden er 13.45. Liv står ved C-43. Liv åbner tirsdag."
        for request in [
            "Ret kun tiden til 14.15.", "Ret kun Liv til Signe.", "Ret kun 43 til 44.",
            "Ret kun 13 til 12.", "Ret ikke tirsdag til onsdag.",
            "Ret kun tirsdag til onsdag hvis Liv accepterer.",
            "Ret kun tirsdag til onsdag. Gem hos min kollega.",
            "Skift kun tirsdag ud med onsdag. Gem og send den.",
            "Der skal stå onsdag i stedet for tirsdag. Ændr også C-43.",
            "Forklar «Ret kun tirsdag til onsdag».",
        ] {
            XCTAssertNil(AgentRevisionEdit.explicitSubstitution(source: source, request: request), request)
        }
    }
}
