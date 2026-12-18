import XCTest
import Foundation
@testable import PhoneAgentCore

final class SharedLinkTests: XCTestCase {
    let url = "https://example.org/shared/notes"

    func testReviewIntentKeepsExactLinkAndExcludesOtherSources() {
        func target(_ goal: String) -> String? {
            AgentSharedLink.target(AgentRecord(owner: UUID(), goal: goal, model: "fixture"))
        }
        XCTAssertEqual(target("\(url) hvordan ville du designe denne app?"), url)
        XCTAssertEqual(target("Gennemgå \(url)"), url)
        for text in ["Åbn ikke \(url)", "Oversæt “Læs \(url)”", "\(url) og \(url)", "Læs \(url)?token=secret",
                     "Forklar linket uden at åbne det \(url)", "Send \(url) til ham", "Hej \(url)"] {
            XCTAssertNil(target(text), text)
        }
    }

    @MainActor func testNoGuessBeforeAuthorizedRead() async throws {
        for available in [false, true] {
            let store = try AgentTaskStore()
            let record = AgentRecord(owner: UUID(), goal: "\(url) hvordan ville du designe denne app?", model: "fixture")
            try store.save(record)
            var calls = 0
            let result = try await PhoneAgentLoop(store: store).run(record.id,
                tools: available ? [.init("web_read", "Kilde")] : [],
                model: { _, _ in XCTFail("No source"); return "" },
                execute: { call, _ in
                    calls += 1
                    XCTAssertEqual(call.input, self.url)
                    return .init(call: call, output: "Login", verified: false)
                }, planning: true)
            XCTAssertNotEqual(result.state, .completed)
            XCTAssertEqual(result.answer, "")
            XCTAssertEqual(calls, available ? 1 : 0)
        }
    }

    @MainActor func testReadFirstAndNoRefetchWhenResuming() async throws {
        let store = try AgentTaskStore()
        let record = AgentRecord(owner: UUID(), goal: "Læs \(url)", model: "fixture")
        try store.save(record)
        let loop = PhoneAgentLoop(store: store)
        let tools = [AgentToolSpec("web_read", "Kilde")]
        let start = try await loop.run(record.id, tools: tools, model: { _, _ in XCTFail("Read first"); return "" },
            execute: { call, _ in
                let payload = try JSONEncoder().encode(["url": self.url, "text": "Projektet er en personlig assistent."])
                var receipt = AgentReceipt(call: call, output: String(decoding: payload, as: UTF8.self), verified: true)
                receipt.sourceURLs = [self.url]
                return receipt
            }, limit: 1, planning: true)
        let read = try XCTUnwrap(AgentSharedLink.receipt(start, for: url))
        XCTAssertEqual(read.tool, "web_read")
        let mismatch = ["finish":"Forkert kilde", "evidence":["Projektet er en fitnessapp."]] as [String:Any]
        XCTAssertEqual(AgentSharedLink.resolvingQuote(mismatch, in: start, target: url)["evidence"] as? [String],
                       ["Projektet er en fitnessapp."])
        XCTAssertNil(AgentSharedLink.receipt(start, for: url + "/wrong"))
        let resumed = try await loop.run(record.id, tools: tools, model: { _, _ in
            "{\"finish\":\"Projektet er en personlig assistent.\",\"evidence\":[\"Projektet er en personlig assistent.\"]}"
        }, execute: { _, _ in XCTFail("Fetched twice"); throw PhoneAgentError.missing }, planning: true)
        XCTAssertEqual(resumed.state, .completed, resumed.message)
        XCTAssertEqual(resumed.receipts.count, 1)
    }
}
