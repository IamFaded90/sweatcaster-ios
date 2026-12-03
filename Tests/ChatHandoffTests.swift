import XCTest
@testable import SweatCaster

final class ChatHandoffTests: XCTestCase {
    func testSwitchToPCCarriesCompletedTurnsSincePCLastAnswered() {
        let turns = [
            ChatTurn(prompt: "Earlier PC request", reply: "Answered", source: "PC"),
            ChatTurn(prompt: "Min figur hedder Anna", reply: "Hun kan flyve", source: "Telefon"),
            ChatTurn(prompt: "Mislykket", reply: "Ufuldstændigt", notice: "Afbrudt", source: "Telefon"),
            ChatTurn(prompt: "Lav et billede", reply: "Billede klar", source: "Telefon", imageRequest: true),
            ChatTurn(prompt: "Vælg en farve", reply: "Turkis", source: "OpenAI")
        ]
        let question = "Hvad hedder figuren, og hvilken farve valgte vi?"
        let sent = ChatHandoff.pcMessage(question, turns: turns)
        XCTAssertTrue(sent.hasPrefix(question))
        XCTAssertEqual(sent.components(separatedBy: question).count, 2)
        XCTAssertTrue(sent.contains("Anna"))
        XCTAssertTrue(sent.contains("Turkis"))
        for excluded in ["Earlier PC request", "Mislykket", "Lav et billede"] {
            XCTAssertFalse(sent.contains(excluded))
        }
        XCTAssertEqual(ChatHandoff.pcMessage(question, turns: turns + [
            ChatTurn(prompt: question, reply: "Anna, turkis", source: "PC")
        ]), question)
    }

    func testHandoffFitsPCContractWithoutTruncatingCurrentQuestion() throws {
        let previous = ChatTurn(prompt: String(repeating: "a", count: 2_000),
                                reply: String(repeating: "🎗️", count: 3_000), source: "Telefon")
        for length in [20, 1_800, 1_999, 2_000] {
            let question = String(repeating: "ø", count: length)
            let sent = ChatHandoff.pcMessage(question, turns: [previous])
            XCTAssertTrue(sent.hasPrefix(question))
            XCTAssertLessThanOrEqual(sent.unicodeScalars.count, 2_000)
            XCTAssertNoThrow(try V2ChatRequest(message: sent))
        }
    }
}
