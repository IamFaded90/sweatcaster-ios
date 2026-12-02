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

        let probes = GamingHighlight.sampleTimes(duration: 20)
        check(probes.count == 6 && probes.allSatisfy { $0 > 0 && $0 < 20 }, "Sample at most six interior positions")
        check(GamingHighlight.sampleTimes(duration: .infinity).isEmpty, "Reject unknown duration")
        check(GamingHighlight.sampleTimes(duration: 0.05).isEmpty, "Reject uneditable duration")
        let reply = #"{"moments":[{"frame":90,"observation":"Falsk","start":-300},{"frame":1,"observation":"  Kampen starter  ","start":999},{"frame":1,"observation":"Gentagelse"},{"frame":2,"observation":"Næsten samme udsnit"},{"frame":3,"observation":"Resultattavle"}]}"#
        let options = try GamingHighlight.decode("```json\n" + reply + "\n```", frames: [1: 0.4, 2: 1.1, 3: 17.8], duration: 20)
        check(options.map(\.id) == [1, 3], "Discard invented, duplicated, and overlapping samples")
        check(options[0].observation == "Kampen starter" && options[0].frameTime == 0.4, "Keep observed text and measured time")
        check(options[0].start == 0 && options[0].end == 7, "Clip at start without overrunning")
        check(options[1].start == 13 && options[1].end == 20, "Clip at end without overrunning")
        check(try GamingHighlight.decode(#"{"moments":[]}"#, frames: [1: 0.4], duration: 20).isEmpty, "Allow an honest empty result")
        do {
            _ = try GamingHighlight.decode(reply, frames: [1: .nan, 2: -1, 3: 20], duration: 20)
            preconditionFailure("Accepted only invented and invalid frame times")
        } catch GamingHighlight.Failure.invalidReply { checks += 1 }
        let short = try GamingHighlight.decode(#"{"moments":[{"frame":1,"observation":"Detalje"}]}"#, frames: [1: 0.3], duration: 0.6)
        check(short.count == 1 && short[0].start == 0 && short[0].end == 0.6, "Use only playable duration on very short clips")
        plan.gameVolume = 0.7; plan.musicVolume = 0.2; plan.useMusic = true
        let chosen = try options[1].plan(duration: 20, modifying: plan)
        check(try chosen.segments(duration: 20) == [.init(start: 13, length: 7, rate: 1)], "Apply exactly the previewed time range")
        check(chosen.gameVolume == 0.7 && chosen.musicVolume == 0.2 && chosen.useMusic, "Retain the user’s sound mix")
        print("\(checks) gaming edit checks passed")
    }
}
