import Foundation

@main struct GamingEditChecks {
    static func main() throws {
        var checks = 0
        func check(_ condition: Bool, _ message: String) { precondition(condition, message); checks += 1 }
        func rejects(_ plan: GamingEditPlan, _ duration: Double = 20) {
            do { _ = try plan.segments(duration: duration); preconditionFailure("Accepted invalid plan") }
            catch { checks += 1 }
        }
        var plan = GamingEditPlan.initial(duration: 20)
        check(try plan.segments(duration: 20) == [.init(start: 0, length: 20, rate: 1)], "Initial plan")
        plan.trimStart = 5; plan.trimEnd = 18; plan.slowLast = 3
        let parts = try plan.segments(duration: 20)
        check(parts == [.init(start: 5, length: 10, rate: 1), .init(start: 15, length: 3, rate: 0.5)], "Trim and slow ending")
        check(parts.reduce(0) { $0 + $1.renderedLength } == 16, "Rendered duration")
        plan.slowLast = 13
        check(try plan.segments(duration: 20).count == 1, "Whole selected range slowed")
        let encoded = String(data: try JSONEncoder().encode(plan), encoding: .utf8)!
        check(try GamingEditPlan.decode(encoded, duration: 20) == plan, "JSON roundtrip")
        check(try GamingEditPlan.decode("```json\n" + encoded + "\n```", duration: 20) == plan, "Fenced JSON")
        for bad in ["{}", "I have edited it", "```json\n{}", "[]", encoded + encoded] {
            do { _ = try GamingEditPlan.decode(bad, duration: 20); preconditionFailure("Accepted malformed JSON") }
            catch { checks += 1 }
        }
        var invalid = plan; invalid.trimStart = -1; rejects(invalid)
        invalid = plan; invalid.trimEnd = 21; rejects(invalid)
        invalid = plan; invalid.trimEnd = 5; rejects(invalid)
        invalid = plan; invalid.slowLast = 14; rejects(invalid)
        invalid = plan; invalid.slowLast = -1; rejects(invalid)
        for bad in [0.0, -1, 1.1, Double.nan, Double.infinity] { invalid = plan; invalid.slowRate = bad; rejects(invalid) }
        for bad in [-0.1, 1.1, Double.nan] { invalid = plan; invalid.gameVolume = bad; rejects(invalid); invalid = plan; invalid.musicVolume = bad; rejects(invalid) }
        rejects(plan, .nan); rejects(plan, 0)
        invalid = plan; invalid.question = "Hvilket tidspunkt skal jeg klippe ved?"
        let question = String(data: try JSONEncoder().encode(invalid), encoding: .utf8)!
        do { _ = try GamingEditPlan.decode(question, duration: 20); preconditionFailure("Clarification cannot execute") }
        catch GamingEditPlan.Failure.unsupported(let text) { check(text == invalid.question, "Show clarification") }
        print("\(checks) gaming edit checks passed")
    }
}
