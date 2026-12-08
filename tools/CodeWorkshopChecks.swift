import Foundation

@main struct CodeWorkshopChecks {
    static func main() throws {
        var state = CodeWorkshopState()
        try state.createProject(named: "Tilbud")
        let first = state.activeProject!
        try state.addFile(named: "index.html", text: "original\r\n", to: first)
        let firstFile = state.project(first)!.active!
        try state.addFile(named: "readme.md", text: "Forklaring", to: first)
        let secondFile = state.project(first)!.active!
        try state.open(firstFile, in: first)
        try state.edit("original\n", file: firstFile, in: first)
        precondition(state.project(first)!.files[0].isEdited)
        precondition(state.project(first)!.files[0].original.utf8.elementsEqual("original\r\n".utf8))
        try state.createProject(named: "Andet")
        let second = state.activeProject!
        try state.addFile(named: "index.html", text: "andet", to: second)
        do {
            try state.edit("forkert", file: firstFile, in: first)
            fatalError("Stale project accepted")
        } catch CodeWorkshopState.Failure.invalidSelection {}
        do {
            try state.edit("forkert", file: firstFile, in: second)
            fatalError("Foreign file accepted")
        } catch CodeWorkshopState.Failure.invalidSelection {}
        do {
            try state.addFile(named: "../index.html", text: "", to: second)
            fatalError("Path accepted")
        } catch CodeWorkshopState.Failure.invalidName {}
        do {
            try state.addFile(named: "INDEX.html", text: "", to: second)
            fatalError("Duplicate accepted")
        } catch CodeWorkshopState.Failure.duplicateName {}
        do {
            try state.addFile(named: "large.md", text: String(repeating: "ø", count: 40_000), to: second)
            fatalError("Oversized UTF-8 input accepted")
        } catch CodeWorkshopState.Failure.limit {}
        try state.selectProject(first)
        let pair = try JSONEncoder().encode(state)
        var reopened = try JSONDecoder().decode(CodeWorkshopState.self, from: pair)
        try reopened.validate()
        let diff = CodeWorkshopDiffBuilder.build(leftContent: "behold\r\nfør\r\nsamme\r\n",
                                                rightContent: "behold\r\nefter\r\nsamme\r\n")!
        precondition(diff.hunks.count == 1)
        let changes = diff.rows.filter(\.isChanged)
        precondition(changes.count == 1 && changes[0].leftLineNumber == 2 && changes[0].rightLineNumber == 2)
        precondition(changes[0].leftText.utf8.elementsEqual("før\r".utf8))
        precondition(changes[0].rightText.utf8.elementsEqual("efter\r".utf8))
        precondition(CodeWorkshopDiffBuilder.build(leftContent: "tekst\r\n", rightContent: "tekst\n")!.hunks.count == 1)
        precondition(CodeWorkshopDiffBuilder.build(leftContent: "e\u{301}", rightContent: "é")!.hunks.count == 1)
        precondition(CodeWorkshopDiffBuilder.build(leftContent: String(repeating: "\n", count: 2_401), rightContent: "") == nil)
        precondition(CodeWorkshopPreviewKind(filename: "README.MD") == .markdown)
        precondition(CodeWorkshopPreviewKind(filename: "settings.json") == nil)
        let preview = CodeWorkshopPreviewKind.html.offlinePage(for: #""><p>Simple side</p>"#)!
        precondition(preview.contains(" sandbox ") && preview.contains("&quot;&gt;&lt;p&gt;Simple side"))
        precondition(preview.contains("default-src 'none'") && !preview.contains("<p>Simple side"))
        let svg = CodeWorkshopPreviewKind.svg.offlinePage(for: "<svg/>")!
        precondition(svg.contains("data:image/svg+xml;base64,PHN2Zy8+") && !svg.contains("<svg/>"))
        print("PASS: file comparison, literal Unicode and line endings, limits and isolated preview document construction")
        precondition(reopened.activeProject == first)
        precondition(reopened.project(first)!.tabs == [firstFile, secondFile])
        precondition(reopened.project(first)!.active == firstFile)
        precondition(reopened.project(first)!.files[0].text.utf8.elementsEqual("original\n".utf8))
        precondition(reopened.project(second)!.files[0].text == "andet")
        let baseline = "privat før | 40 kr. 🧪 | privat efter"
        let selected = baseline.range(of: "40 kr. 🧪")!
        let context = try CodeWorkshopAIContext(projectID: first, fileID: firstFile, name: "private-name.txt",
                                                baseline: baseline, selection: NSRange(selected, in: baseline))
        let prompt = try context.prompt(request: "Skift fragt til 240 kr.")
        precondition(prompt.contains("40 kr.") && !prompt.contains("privat") && !prompt.contains("private-name"))
        let response = try context.decodeResult(#"{"replacement":"240 kr. 🧪"}"#)
        let fence = "```"
        let fenced = try context.decodeResult(fence + "json\r\n" + #"{"replacement":"240 kr. 🧪"}"# + "\r\n" + fence)
        precondition(fenced == response)
        do {
            _ = try context.decodeResult(fence + "json\n" + fence)
            fatalError("Empty fenced model answer accepted")
        } catch is DecodingError {}
        let edited = try context.applying(response, to: baseline, projectID: first, fileID: firstFile)
        precondition(edited == "privat før | 240 kr. 🧪 | privat efter")
        do {
            _ = try context.applying(response, to: baseline + "!", projectID: first, fileID: firstFile)
            fatalError("Changed draft accepted")
        } catch CodeWorkshopState.Failure.versionChanged {}
        do {
            _ = try context.applying(response, to: baseline, projectID: second, fileID: firstFile)
            fatalError("Foreign project accepted")
        } catch CodeWorkshopState.Failure.versionChanged {}
        print("PASS: model input carries only the selection; applying preserves surrounding text and rejects stale or foreign context")
        try reopened.close(firstFile, in: first)
        precondition(reopened.project(first)!.active == secondFile)
        let sourceID = UUID()
        try reopened.openTabCopy(id: sourceID, name: "Bil / tilbud", html: "<body>40</body>")
        let projectID = reopened.activeProject!
        let copied = reopened.project(projectID)!.active!
        try reopened.edit("<body>240</body>", file: copied, in: projectID)
        try reopened.openTabCopy(id: sourceID, name: "Bil / tilbud", html: "<body>125</body>")
        precondition(reopened.activeProject == projectID)
        precondition(reopened.project(projectID)!.files.first?.text == "<body>240</body>")
        precondition(reopened.project(projectID)!.files.first?.original == "<body>40</body>")
        print("PASS: tab project copy is local, stable and never overwrites an edited version")
        precondition(reopened.project(first)!.active == secondFile)
        try reopened.validate()
        print("PASS: restore tabs and edited bytes, original retained, project isolation, invalid paths, duplicates and limits")
    }
}