import Foundation

@main struct CodeBotMiniAppChecks {
    static func main() throws {
        let page = CodeBotTabContent(title: "Mine tilbud", summary: "Sammenligner to beløb.",
                                     html: "<body><button>Beregn</button></body>")
        let exported = try CodeBotMiniAppPackage.export(page)
        let encoded = String(decoding: exported, as: UTF8.self)
        precondition(encoded.contains("fadedai-miniapp") && !encoded.contains("\"id\""))
        let first = try CodeBotMiniAppPackage.importTab(exported)
        let second = try CodeBotMiniAppPackage.importTab(exported)
        precondition(first.page == page && second.page == page)
        precondition(first.id != second.id && first.wheelID != second.wheelID)

        let old = CodeBotTab(id: first.id, page: .init(title: "Test", summary: "Test",
            html: "<body>\n<script>const key='é';</script></body>"))
        let changed = CodeBotTab(id: old.id, page: .init(title: "Test", summary: "Test",
            html: "<body>\n<script>const key='e\u{301}';</script></body>"))
        let revision = CodeBotInstalledTab(changed, replacing: CodeBotInstalledTab(old))
        let review = CodeBotTabComparison(old.page, changed.page)
        precondition(old != changed && revision.recovery == old)
        precondition(review.summary == "Ændret · kode" && review.firstLine == 2)
        precondition(review.before.utf8.elementsEqual("é".utf8) && review.after.utf8.elementsEqual("e\u{301}".utf8))
        precondition(CodeBotInstalledTab(changed, replacing: revision).recovery == old)
        print("PASS: literal Unicode source changes retain recovery and appear in revision review")

        let wrongVersion = encoded.replacingOccurrences(of: "\"version\":1", with: "\"version\":2")
        do {
            _ = try CodeBotMiniAppPackage.importTab(Data(wrongVersion.utf8))
            fatalError("Unknown format version accepted")
        } catch CodeBotMiniAppPackage.Failure.unsupportedVersion {}
        do {
            _ = try CodeBotMiniAppPackage.importTab(Data(repeating: 0, count: CodeBotMiniAppPackage.maximumBytes + 1))
            fatalError("Oversized input accepted")
        } catch CodeBotMiniAppPackage.Failure.tooLarge {}
        do {
            _ = try CodeBotMiniAppPackage.importTab(Data("{}".utf8))
            fatalError("Unrelated JSON accepted")
        } catch CodeBotMiniAppPackage.Failure.invalid {}
        do {
            let invalid = CodeBotTabContent(title: "", summary: "Mangler titel.", html: "<body></body>")
            _ = try CodeBotMiniAppPackage.export(invalid)
            fatalError("Invalid miniapp exported")
        } catch CodeBotMiniAppPackage.Failure.invalid {}

        let readyJSON = String(decoding: try JSONEncoder().encode(page), as: UTF8.self)
        let readyDraft = try CodeBotTabDraftRequest.localDraft(readyJSON)
        precondition(readyDraft == page)
        let fence = String(repeating: "\u{0060}", count: 3)
        let fencedDraft = try CodeBotTabDraftRequest.localDraft(fence + "json\n" + readyJSON + "\n" + fence)
        precondition(fencedDraft == page)
        let trailingComma = try CodeBotTabDraftRequest.localDraft(readyJSON + ",")
        precondition(trailingComma == page)
        do {
            _ = try CodeBotTabDraftRequest.localDraft(readyJSON + "," + readyJSON)
            fatalError("Two competing local drafts were accepted")
        } catch CodeBotMiniAppPackage.Failure.invalid {}

        let expectedHTML = "<body>\r\n\t<script>const text = 'før\\\nefter';</script></body>"
        let invalidJSON = #"{"title":"Linjeskift","summary":"Bevar rå tegn.","html":""# + expectedHTML + #""}"#
        let repaired = try CodeBotTabDraftRequest.localDraft(fence + "json\r\n" + invalidJSON + "\r\n" + fence)
        precondition(repaired.html.utf8.elementsEqual(expectedHTML.utf8))
        do {
            _ = try CodeBotTabDraftRequest.localDraft(String(invalidJSON.dropLast(10)))
            fatalError("Control escaping accepted a truncated response")
        } catch CodeBotMiniAppPackage.Failure.invalid {}

        let incomplete = CodeBotTabContent(title: page.title, summary: page.summary, html: "<body><button>")
        do {
            _ = try CodeBotTabDraftRequest.localDraft(String(decoding: try JSONEncoder().encode(incomplete), as: UTF8.self))
            fatalError("Incomplete streamed draft accepted")
        } catch CodeBotMiniAppPackage.Failure.invalid {}
        let draftRequest = CodeBotTabDraftRequest(brief: "Skift etiketten", previous_html: page.html)
        let requestJSON = String(decoding: try JSONEncoder().encode(draftRequest), as: UTF8.self)
        precondition(requestJSON.contains("\"previous_html\"") && requestJSON.contains("Skift etiketten"))

        if CommandLine.arguments.count == 2 {
            let raw = try String(contentsOfFile: CommandLine.arguments[1], encoding: .utf8)
            let live = try CodeBotTabDraftRequest.localDraft(raw)
            let html = live.html.lowercased()
            precondition(live.title.localizedCaseInsensitiveContains("Prisregner"))
            precondition(html.components(separatedBy: "<input").count == 3 && html.contains("<button"))
            print("PASS: real local model draft for Prisregner includes two inputs and a button")
        }

        print("PASS: mini-app round-trip, fresh identity, unknown versions and bounds, selected local draft JSON and unchanged PC payload shape")
    }
}
