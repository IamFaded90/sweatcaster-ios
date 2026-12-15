import Foundation
import XCTest
@testable import SweatCaster

final class XXSStreamGuardTests: XCTestCase {
    private func checkHidden(_ block: String, prefix: String = "") {
        for end in Array(block.indices) + [block.endIndex] {
            let input = prefix + String(block[..<end])
            XCTAssertEqual(Qwen35HauhauCS.removingEmptyThinkingPrefix(input, streaming: true), prefix)
        }
        XCTAssertEqual(Qwen35HauhauCS.removingEmptyThinkingPrefix(prefix + block, streaming: false), prefix)
    }

    func testEverySnapshotOfInternalBlocksRemainsHidden() {
        checkHidden("<think>\nprivat æøå\n</think>")
        checkHidden("<think>indre<think>flere</think>ord</think>")
        checkHidden("<analysis>ikke et svar</analysis>", prefix: "Svar. ")
        checkHidden("<THINK>intern</THINK>")
        checkHidden("<tool_call>{\"name\":\"dato\",\"arguments\":{}}</tool_call>")
        checkHidden("<|tool_call|>forslag<|/tool_call|>", prefix: "Hej! ")
        checkHidden("<tool_response>internt resultat</tool_response>")
    }

    func testAnswerAfterConsecutiveBlocksAndRoleMarkers() {
        let input = "  <think>\n</think>\n<think>kun internt</think>\n\nHej, Rønn! 🥝"
        for streaming in [true, false] {
            XCTAssertEqual(Qwen35HauhauCS.removingEmptyThinkingPrefix(input, streaming: streaming), "Hej, Rønn! 🥝")
            XCTAssertEqual(Qwen35HauhauCS.removingEmptyThinkingPrefix(
                "<|im_start|>assistant\nHej<|im_end|><|im_start|>user\nnæste", streaming: streaming), "Hej")
            XCTAssertEqual(Qwen35HauhauCS.removingEmptyThinkingPrefix(
                "Før <think>skjul</think>efter", streaming: streaming), "Før efter")
        }
    }

    func testTruncatedModelControlNeverBecomesFinalText() {
        for suffix in ["<th", "</thin", "<think>ufærdig", "<tool_c", "<tool_call>indhold",
                       "<|im_", "<|im_end|>", "<|endoftext|>", "<|tool_cal"] {
            XCTAssertEqual(Qwen35HauhauCS.removingEmptyThinkingPrefix("Hej" + suffix, streaming: false), "Hej")
        }
    }

    func testWholeControlCallsAreForTheTaskLoopOnly() {
        for call in [#"{"tool":"calculator","input":"63*2"}"#,
                     #"{"input":{"title":"test"},"tool":"document_create"}"#,
                     #"[{"tool":"date","input":0}]"#,
                     #"{"name":"web_search","arguments":{}}"#,
                     #"{"tool_calls":[{"function":{"name":"date","arguments":"{}"}}]}"#] {
            checkHidden(call)
            for streaming in [true, false] {
                XCTAssertEqual(Qwen35HauhauCS.removingEmptyThinkingPrefix(
                    "<think>privat</think>\n" + call, streaming: streaming, task: true), call)
            }
        }
        for proposal in [#"Tekst {"tool":"date","input":"0"}"#, "<tool_call>ugyldigt</tool_call> tekst",
                         #"{"finish":"Eksempel <think>ord</think>","evidence":[]}"#] {
            XCTAssertEqual(Qwen35HauhauCS.removingEmptyThinkingPrefix(proposal, streaming: false, task: true), proposal)
        }
    }

    func testPreservesLiteralExamplesAndUnrelatedJSON() {
        for example in ["Vis <think></think>", "Tre < fire og 5 > 2.", "Hej <thing>!",
                        "Brug `<think>eksempel</think>` i koden.",
                        "```json\n{\"tool\":\"date\",\"input\":0}\n```",
                        "~~~xml\n<tool_call>vist som kode</tool_call>\n~~~",
                        #"{"tool":"hammer","price":49}"#, #"{"text":"<think>ord</think>"}"#,
                        #"[{"name":"København","population":670000}]"#, "[Læs mere](https://example.test)"] {
            for streaming in [true, false] {
                XCTAssertEqual(Qwen35HauhauCS.removingEmptyThinkingPrefix(example, streaming: streaming), example)
            }
        }
    }
}
