import XCTest
@testable import SweatCaster

final class DayPlanTests: XCTestCase {
    func testDanishSchedulingWithoutStealingGeneralQuestionsOrBookings() {
        XCTAssertTrue(DayPlan.command("Kan du lægge en plan for i morgen med 30 min løb og 20 min indkøb?"))
        XCTAssertTrue(DayPlan.command("Hjælp mig lige med at planlægge min dag."))
        XCTAssertTrue(DayPlan.command("Åbn min dagsplan"))
        for text in ["Hvad er en dagsplan?", "Planlæg min rejse i morgen", "Planlæg ikke min dag",
                     "Book min dag i kalenderen", "Skriv om hvordan man kan planlægge sin dag"] {
            XCTAssertFalse(DayPlan.command(text), text)
        }
    }

    func testPlanKeepsIDsAndDoesNotDuplicate() throws {
        let cal = Calendar(identifier: .gregorian)
        let today = cal.startOfDay(for: zero)
        let tomorrow = try XCTUnwrap(cal.date(byAdding: .day, value: 1, to: today))
        let existing = DayPlan.Task(title: "Løb", minutes: 45, reminderID: "r1")
        let original = DayPlan.Draft(day: tomorrow, start: tomorrow, end: tomorrow.addingTimeInterval(28_800), tasks: [existing])
        let parsed = try XCTUnwrap(DayPlan.request("Lav en dagsplan i morgen med 30 min løb og 20 min indkøb", now: today, calendar: cal))
        XCTAssertEqual(parsed.day, tomorrow)
        let result = DayPlan.adding(parsed, to: original, calendar: cal)
        XCTAssertEqual(result.id, original.id)
        XCTAssertEqual(result.tasks.map(\.title), ["Løb","indkøb"])
        XCTAssertEqual(result.tasks[0], existing)
        XCTAssertEqual(result.tasks[1].minutes, 20)
        XCTAssertEqual(DayPlan.adding(parsed, to: result, calendar: cal).tasks, result.tasks)
        XCTAssertTrue(DayPlan.request("Planlæg min dag med 9999 minutter svømning")?.tasks.isEmpty == true)
    }

    func testEditsRequireSpecificUnbookedTarget() throws {
        let meeting = DayPlan.Task(title: "Møde", receipt: "I kalender")
        let call = DayPlan.Task(title: "Opkald", minutes: 40)
        let draft = DayPlan.Draft(day: zero, start: date(0), end: date(600), tasks: [meeting, call])
        let shorter = try DayPlan.edit("Gør opkald 10 minutter kortere", draft: draft)
        XCTAssertEqual(shorter.tasks[1].minutes, 30)
        XCTAssertEqual(shorter.tasks[1].id, call.id)
        XCTAssertEqual(shorter.tasks[0], meeting)
        XCTAssertEqual(try DayPlan.edit("15 minutters pause", draft: draft).pause, 15)
        XCTAssertThrowsError(try DayPlan.edit("Flyt møde til kl. 12", draft: draft))
        XCTAssertThrowsError(try DayPlan.edit("Slet opkald", draft: draft))
        XCTAssertThrowsError(try DayPlan.edit("Flyt ikke opkald til kl. 12", draft: draft))
        var ambiguous = draft
        ambiguous.tasks.append(.init(title: "Opkald"))
        XCTAssertThrowsError(try DayPlan.edit("Flyt opkald til kl. 12", draft: ambiguous))
    }

    func testFirstAndLastAdjustmentsAreAtomicAndKeepTaskIdentity() throws {
        let last = DayPlan.Task(title: "Træning", minutes: 45)
        let middle = DayPlan.Task(title: "Læs", minutes: 10, reminderID: "R")
        let first = DayPlan.Task(title: "Hent pakken", minutes: 15)
        let plan = DayPlan.Draft(day: zero, start: zero, end: date(200), tasks: [last, middle, first])
        let updated = try DayPlan.edit("Hent pakken først og læg træning sidst", draft: plan)
        XCTAssertEqual(updated.tasks.map(\.id), [first.id, middle.id, last.id])
        XCTAssertEqual(updated.tasks[1], middle)
        XCTAssertEqual(try DayPlan.arrange(updated, busy: []).slots.map(\.task), [first.id, middle.id, last.id])
        XCTAssertEqual(try DayPlan.edit("Sæt læs først", draft: updated).tasks.first?.id, middle.id)
        XCTAssertThrowsError(try DayPlan.edit("Flyt læs først og læg ny opgave sidst", draft: plan))
        XCTAssertThrowsError(try DayPlan.edit("Læs først og læs sidst", draft: plan))
        XCTAssertEqual(plan.tasks, [last, middle, first])
    }

    func testDayChangeDoesNotRetargetAnOldDraftOrReceipt() throws {
        let old = DayPlan.Draft(day: zero, start: date(0), end: date(300),
            tasks: [.init(title: "B",receipt: "Booket"), .init(title: "A",notBefore:date(30))])
        let next = DayPlan.moved(old, to: date(1440), calendar: Calendar(identifier: .gregorian))
        XCTAssertNotEqual(next.id, old.id)
        XCTAssertEqual(next.tasks.map(\.title), ["A"])
        XCTAssertEqual(next.tasks.first?.notBefore, date(1470))
        XCTAssertEqual(old.tasks.first?.receipt, "Booket")
    }
    func testBrowsingDaysRestoresUnsavedEditsWithoutCopyingOrResurrecting() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        var browsing = DayPlan.Browsing()
        let original = DayPlan.Draft(day: zero, start: date(540), end: date(1080),
                                     tasks: [.init(title: "Læs"), .init(title: "Møde", receipt: "Booket")])
        let next = browsing.select(date(1440), current: original, saved: [], calendar: cal)
        XCTAssertTrue(next.tasks.isEmpty)
        XCTAssertNotEqual(next.id, original.id)
        XCTAssertEqual(next.start, date(1980))
        let back = browsing.select(zero, current: next, saved: [], calendar: cal)
        XCTAssertEqual(back.id, original.id)
        XCTAssertEqual(back.tasks, original.tasks)
        browsing.forget(original.id)
        XCTAssertTrue(browsing.select(zero, current: next, saved: [], calendar: cal).tasks.isEmpty)
        XCTAssertEqual(browsing.select(zero, current: next, saved: [original], calendar: cal).id, original.id)
    }
    private let zero = Date(timeIntervalSince1970: 0)
    private func date(_ minutes: Int) -> Date { zero.addingTimeInterval(Double(minutes * 60)) }
    func testTasksFitAroundMeetingsWithActualBreaks() throws {
        let a = DayPlan.Task(title: "A", minutes: 30), b = DayPlan.Task(title: "B", minutes: 30)
        let draft = DayPlan.Draft(day: zero, start: date(0), end: date(180), pause: 10, tasks: [a,b])
        let plan = try DayPlan.arrange(draft, busy: [.init(start: date(50), end: date(90), source: "Møde")])
        XCTAssertEqual(plan.slots.map(\.start), [date(0),date(100)])
        XCTAssertEqual(plan.slots.map(\.end), [date(30),date(130)])
    }
    func testShortenMoveAndSkipChangePlacementWithoutChangingSourceIDs() throws {
        var a = DayPlan.Task(title: "A", minutes: 60), b = DayPlan.Task(title: "B", minutes: 30)
        var draft = DayPlan.Draft(day: zero, start: date(0), end: date(70), pause: 10, tasks: [a,b])
        XCTAssertEqual(try DayPlan.arrange(draft, busy: []).unplaced, [b.id])
        a.minutes = 20; a.notBefore = date(40); draft.tasks = [a,b]
        XCTAssertEqual(try DayPlan.arrange(draft, busy: []).slots.first?.task, b.id)
        draft.tasks[0].skip = true; XCTAssertEqual(try DayPlan.arrange(draft, busy: []).slots.map(\.task), [b.id])
        XCTAssertEqual(draft.tasks[0].id, a.id)
    }
    func testPriorityBookedTasksAndMalformedWindows() throws {
        let old = DayPlan.Task(title: "Already booked", receipt: "Gemt i Kalender")
        let low = DayPlan.Task(title: "low", minutes: 10, priority: 0), high = DayPlan.Task(title: "high", minutes: 10, priority: 3)
        var draft = DayPlan.Draft(day: zero, start: date(0), end: date(30), pause: 0, tasks: [old,low,high])
        XCTAssertEqual(try DayPlan.arrange(draft, busy: []).slots.map(\.task), [high.id,low.id])
        draft.end = date(-1); XCTAssertThrowsError(try DayPlan.arrange(draft, busy: []))
        draft.end = date(30); draft.tasks[1].minutes = -10; XCTAssertThrowsError(try DayPlan.arrange(draft, busy: []))
    }
    func testPlanAndReceiptsSurviveReopenAndDelete() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString); defer { try? FileManager.default.removeItem(at: root) }
        let store = DayPlan.Store(botID: UUID(), root: root)
        let draft = DayPlan.Draft(day: zero, start: date(0), end: date(60), tasks: [.init(title: "Call", reminderID: "native-source", receipt: "Booked")])
        try store.save(draft); XCTAssertEqual(try store.load().first?.tasks.first?.reminderID, "native-source")
        XCTAssertEqual(try store.load().first?.tasks.first?.receipt, "Booked"); try store.remove(draft.id); XCTAssertTrue(try store.load().isEmpty)
    }
}
