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
        precondition(reopened.activeProject == first)
        precondition(reopened.project(first)!.tabs == [firstFile, secondFile])
        precondition(reopened.project(first)!.active == firstFile)
        precondition(reopened.project(first)!.files[0].text.utf8.elementsEqual("original\n".utf8))
        precondition(reopened.project(second)!.files[0].text == "andet")
        try reopened.close(firstFile, in: first)
        precondition(reopened.project(first)!.active == secondFile)
        try reopened.validate()
        print("PASS: restore tabs and edited bytes, original retained, project isolation, invalid paths, duplicates and limits")
    }
}