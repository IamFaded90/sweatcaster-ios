import Foundation

@main enum LabListeningChecks {
    static func main() {
        var meter = LabMicrophonePeak()
        meter.record(energy: .infinity, samples: 1)
        meter.record(energy: .nan, samples: 1)
        meter.record(energy: 100, samples: 0)
        precondition(meter.read() == 0)
        meter.record(energy: 0.0001, samples: 1)
        let soft = meter.read()
        meter.record(energy: 0.04, samples: 4)
        meter.record(energy: 0.0001, samples: 1)
        let strong = meter.read()
        precondition(soft > 0 && soft < strong && strong < 1)
        precondition(meter.read() == 0)
        meter.record(energy: 10, samples: 10)
        precondition(meter.read() == 1)

        typealias Policy = LabListeningPolicy
        precondition(Policy.supported("da-DK") && Policy.supported("en-US"))
        for language in ["", "en", "en-GB", "da", "../da-DK"] { precondition(!Policy.supported(language)) }

        var state = Policy()
        let old = state.begin()
        precondition(state.phase == .preparing)
        state = Policy() // Interrupted during permission prompt.
        state.opened(old, at: 1)
        precondition(state.phase == .idle)
        let id = state.begin()
        state.opened(id, at: 10)
        precondition(state.phase == .listening)
        precondition(state.result(old, text: "Den gamle tekst", final: true, failed: false, at: 11) == .wait)
        precondition(state.text.isEmpty)
        precondition(state.result(id, text: "Et ufuldstændigt", final: false, failed: false, at: 12) == .wait)
        precondition(state.text == "Et ufuldstændigt")
        precondition(state.tick(id, at: 14.1, lastSound: 12) == .wait)
        precondition(state.tick(id, at: 15, lastSound: 14.9) == .wait) // Speech continues.
        precondition(state.result(id, text: "En hel sætning.", final: false, failed: false, at: 16) == .wait)
        precondition(state.tick(id, at: 17.2, lastSound: 16) == .wait)
        precondition(state.result(id, text: "En hel sætning.", final: false, failed: false, at: 17.2) == .wait)
        precondition(state.tick(id, at: 17.4, lastSound: 16) == .closeInput) // Duplicate partial did not reset.
        precondition(state.phase == .finalizing)
        precondition(state.finish(id, at: 18) == .wait) // Stop twice.
        precondition(state.result(id, text: "  Min hele sætning.\n", final: true, failed: false, at: 18.2)
            == .deliver("Min hele sætning."))
        precondition(state.phase == .idle && state.text.isEmpty && state.turn == nil)
        precondition(state.result(id, text: "En gang til", final: true, failed: false, at: 19) == .wait)

        let empty = state.begin()
        state.opened(empty, at: 10)
        precondition(state.tick(empty, at: 64.999, lastSound: 0) == .wait)
        precondition(state.tick(empty, at: 65, lastSound: 65) == .closeInput)
        precondition(state.tick(empty, at: 68.99, lastSound: 68.99) == .wait)
        precondition(state.tick(empty, at: 69, lastSound: 69) == .fail(Policy.missing))
        precondition(state.result(empty, text: "For sent", final: true, failed: false, at: 70) == .wait)

        let stop = state.begin()
        state.opened(stop, at: 0)
        precondition(state.finish(stop, at: 1) == .closeInput)
        precondition(state.result(stop, text: "All done!", final: true, failed: false, at: 2) == .deliver("All done!"))
        let stale = state.begin()
        state.opened(stale, at: 0)
        _ = state.result(stale, text: "ikke bekræftet", final: false, failed: false, at: 2)
        precondition(state.tick(stale, at: 4.3, lastSound: 2) == .closeInput)
        precondition(state.tick(stale, at: 9, lastSound: 9) == .fail(Policy.interrupted))
        let failed = state.begin()
        state.opened(failed, at: 0)
        precondition(state.result(failed, text: "ikke send", final: true, failed: true, at: 4) == .fail(Policy.interrupted))
        let silent = state.begin()
        state.opened(silent, at: 0)
        precondition(state.result(silent, text: " \n ", final: true, failed: false, at: 1) == .fail(Policy.missing))
        let cancelled = state.begin()
        state.opened(cancelled, at: 0)
        _ = state.result(cancelled, text: "Brugeren afbrød", final: false, failed: false, at: 1)
        state = Policy()
        precondition(state.result(cancelled, text: "Skal ikke leveres", final: true, failed: false, at: 2) == .wait)
        precondition(state.text.isEmpty && state.phase == .idle)
        print("PASS LabListeningChecks · sprog, talepause, aktiv tale, 55 s, stop, afbrydelse og sene svar")
    }
}
