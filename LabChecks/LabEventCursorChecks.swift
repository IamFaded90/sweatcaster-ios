import Foundation

@main struct LabEventCursorChecks {
    static func main() throws {
        let start = Date(timeIntervalSince1970: 100)
        var cursor = LabEventCursor(now: start)
        cursor.complete(ids: ["one"], nextBoundary: ["one"], until: start.addingTimeInterval(60))
        var resumed = try JSONDecoder().decode(LabEventCursor.self, from: JSONEncoder().encode(cursor))
        precondition(resumed == cursor)
        resumed.complete(ids: ["one", "two"], nextBoundary: ["one", "two"], until: start.addingTimeInterval(120))
        precondition(resumed.pending == 2)
        resumed.complete(ids: ["late"], nextBoundary: [], until: start)
        precondition(resumed.pending == 2 && resumed.boundary == ["one", "two"])
        precondition(LabEventCursor(now: start).consent != cursor.consent)
        print("PASS hændelser · gemt samtykke, overlappende vinduer, forældet svar og ny aktivering")
    }
}
