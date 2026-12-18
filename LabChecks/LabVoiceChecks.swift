import Foundation

@MainActor private enum TestState {
    static var drops = 0
    static var releases = 0
    static var rendering = false
    static var holdRelease = false
    static var unloading = false
}
@MainActor enum LocalCompute { static var headroom: UInt64 = 2_500 * 1_048_576 }
@MainActor enum GGUFPhoneRuntime { static func releaseIdleWeights() { TestState.drops += 1 } }
@MainActor enum LabClone {
    static func unload() async {
        TestState.releases += 1
        TestState.unloading = true
        while TestState.holdRelease { await Task.yield() }
        TestState.unloading = false
    }
}
@MainActor enum LabSuper { static func unload() async {} }

@main struct LabVoiceChecks {
    static func fails(_ action: () throws -> Void) {
        do { try action(); fatalError("Expected refusal") } catch { }
    }

    @MainActor static func main() async throws {
        var settings = LabVoiceSettings(language:"en-US", rate:4, pitch:0, automatic:true)
        assert(settings.readsNewAnswers && settings.playbackRate == 1.35 && settings.pitchMultiplier == 0.75)
        settings.select(.init(kind:.eleven,id:"test",name:"Test"))
        assert(!settings.automatic)
        settings.automatic = true
        let restored = try JSONDecoder().decode(LabVoiceSettings.self,from:JSONEncoder().encode(settings))
        assert(!restored.readsNewAnswers && restored.language == "en-US")
        let supertonic = LabVoiceChoice(kind:.supertonic,id:"F1",name:"Test")
        precondition(LabVoicePlan.testVoices(restored,compare:false,installed:supertonic).isEmpty)
        let local = LabVoicePlan.testVoices(restored,compare:true,installed:supertonic)
        precondition(local.map(\.choice.kind) == [.system,.supertonic] && local.allSatisfy{ $0.language == "en-US" })
        let clone = LabVoiceSettings(choice:.init(kind:.clone,id:"local",name:"Test"))
        precondition(LabVoicePlan.testVoices(clone,compare:true,installed:supertonic).map(\.choice.kind) == [.clone,.system,.supertonic])
        precondition(LabVoicePlan.testVoices(local[1],compare:true,installed:supertonic).count == 2)
        precondition(LabVoicePlan.testVoices(local[0],compare:true,installed:clone.choice) == [local[0]])
        print("PASS local test voices · optional engine comparison, no online test or unsolicited clone")
        let sentence = String(repeating:"Her er æ, ø og å. One more question? 👨‍👩‍👧‍👦 ", count:32) + String(repeating:"ø",count:600)
        for (kind,max) in [(LabVoiceChoice.Kind.clone,185),(.supertonic,220),(.system,500)] {
            let parts = try LabVoicePlan.sections(sentence,kind:kind)
            assert(parts.allSatisfy { (1...max).contains($0.count) })
            assert(parts.joined().filter { !$0.isWhitespace } == sentence.filter { !$0.isWhitespace })
        }
        let one = try LabVoicePlan.sections(String(repeating:"a",count:1000),kind:.eleven)
        assert(one.count == 1)
        fails { _ = try LabVoicePlan.sections(one[0]+"a",kind:.eleven) }
        fails { _ = try LabVoicePlan.sections(" \n ",kind:.clone) }
        fails { _ = try LabVoicePlan.sections(String(repeating:"x",count:48001),kind:.system) }
        assert(LabVoicePlan.mouth(decibels:.nan) == 0 && LabVoicePlan.mouth(decibels:-100) == 0 && LabVoicePlan.mouth(decibels:-8) == 1)
        print("PASS voice choices, no automatic cloud, lossless chunks, single request, live audio meter")
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at:root) }
        let owner = UUID()
        let shelf = LabAudioShelf(owner:owner,root:root), other = LabAudioShelf(owner:UUID(),root:root)
        let bytes = Data("RIFF1234WAVEfmt 1234".utf8)
        let clip = try shelf.save(bytes,title:"../../Møller & co")
        let read = try LabAudioShelf(owner:owner,root:root).read(clip.id)
        assert(read == bytes && clip.url.pathExtension == "wav" && clip.name == "Møller  co")
        fails { _ = try other.read(clip.id) }
        fails { try other.remove(clip.id) }
        fails { _ = try shelf.save(Data("Invalid audio file".utf8),title:"Test") }
        let mp3 = try other.save(Data("ID3abc123456789012".utf8),title:"Sang")
        let caf = try shelf.save(Data("caff123456789012".utf8),title:"Tale")
        assert(caf.url.pathExtension == "caf" && mp3.url.pathExtension == "mp3")
        try shelf.remove(clip.id)
        fails { _ = try shelf.read(clip.id) }
        let path = clip.url.deletingLastPathComponent()
        try shelf.purge()
        try fm.createSymbolicLink(at:path,withDestinationURL:mp3.url.deletingLastPathComponent())
        fails { _ = try shelf.list() }
        fails { try shelf.purge() }
        let stillThere = try other.list()
        assert(stillThere.count == 1)
        print("PASS per-bot shelf, save, reopen, file types, deletion, refusal of symlinks and foreign clips")
        let first = try await LabVoiceGate.run(engine:.clone,minimumMiB:1800) { 9 }
        let second = try await LabVoiceGate.run(engine:.clone,minimumMiB:1800) { 2 }
        assert(first+second == 11 && TestState.releases == 0)
        try await LabVoiceGate.run(engine:.supertonic,minimumMiB:600) { assert(TestState.releases == 1) }
        try await LabVoiceGate.beginInference()
        assert(TestState.releases == 2 && LabVoiceGate.busy)
        LabVoiceGate.endInference()
        LocalCompute.headroom = 400 * 1_048_576
        do {
            try await LabVoiceGate.run(engine:.supertonic,minimumMiB:600) { () }
            fatalError("Low RAM")
        } catch LabVoiceFailure.memory {}
        LocalCompute.headroom = 2500 * 1_048_576
        let rendering = Task {
            try await LabVoiceGate.run(engine:.clone,minimumMiB:1800) {
                try await Task.sleep(for:.seconds(5))
            }
        }
        while !LabVoiceGate.busy { await Task.yield() }
        rendering.cancel()
        do { try await rendering.value; fatalError() } catch is CancellationError {}
        assert(!LabVoiceGate.busy)
        try await LabVoiceGate.run(engine:.clone,minimumMiB:1800) { LabVoiceGate.pressure() }
        assert(TestState.releases == 4 && TestState.drops >= 6 && !LabVoiceGate.busy)
        try await LabVoiceGate.run(engine:.supertonic,minimumMiB:600) { await LabVoiceGate.releaseIfIdle() }
        assert(TestState.releases == 4)
        await LabVoiceGate.releaseIfIdle()
        await LabVoiceGate.releaseIfIdle()
        assert(TestState.releases == 5 && !LabVoiceGate.busy)
        print("PASS simulated RAM refusal, engine swaps, cancel, pressure and release before inference")
        try await checkSelection()
    }

    @MainActor private static func waitForState(_ reached: () -> Bool) async throws {
        for _ in 0..<200 {
            if reached() { return }
            try await Task.sleep(for:.milliseconds(5))
        }
        fatalError("Voice gate did not reach the expected state")
    }

    @MainActor private static func checkSelection() async throws {
        precondition(!LabVoiceGate.needsPreparation)
        let cold = TestState.drops
        try await LabVoiceGate.prepareForSelection()
        precondition(TestState.drops == cold + 1 && !LabVoiceGate.needsPreparation)

        // Selection waits until the active renderer has really returned.
        let render = Task {
            try await LabVoiceGate.run(engine:.clone,minimumMiB:1800) {
                TestState.rendering = true
                try await waitForState { !TestState.rendering }
            }
        }
        try await waitForState { TestState.rendering }
        let drops = TestState.drops
        let releases = TestState.releases
        let prepare = Task { try await LabVoiceGate.prepareForSelection() }
        try await Task.sleep(for:.milliseconds(75))
        precondition(LabVoiceGate.needsPreparation && LabVoiceGate.busy)
        precondition(TestState.drops == drops && TestState.releases == releases)
        TestState.rendering = false
        try await render.value
        try await prepare.value
        precondition(TestState.drops == drops+1 && TestState.releases == releases+1)
        precondition(!LabVoiceGate.needsPreparation)

        // Cancellation of a queued pick cannot clear a running inference.
        try await LabVoiceGate.beginInference()
        let protected = TestState.drops
        let queued = Task { try await LabVoiceGate.prepareForSelection() }
        await Task.yield()
        queued.cancel()
        do { try await queued.value; fatalError("Cancelled waiter selected a model") } catch is CancellationError {}
        LabVoiceGate.pressure()
        await LabVoiceGate.releaseIfIdle()
        precondition(LabVoiceGate.busy && TestState.drops == protected)
        LabVoiceGate.endInference()
        precondition(!LabVoiceGate.busy && TestState.drops == protected+1)

        // A cancelled selection keeps the gate until both engines finish
        // unloading. A stale inference end cannot release this reservation.
        try await LabVoiceGate.run(engine:.supertonic,minimumMiB:600) { () }
        precondition(LabVoiceGate.needsPreparation && !LabVoiceGate.busy)
        TestState.holdRelease = true
        let cancelling = Task { try await LabVoiceGate.prepareForSelection() }
        try await waitForState { TestState.unloading }
        cancelling.cancel()
        LabVoiceGate.endInference()
        precondition(LabVoiceGate.busy)
        let waiting = Task {
            try await LabVoiceGate.beginInference()
            defer { LabVoiceGate.endInference() }
            precondition(!TestState.unloading)
        }
        try await Task.sleep(for:.milliseconds(75))
        TestState.holdRelease = false
        do { try await cancelling.value; fatalError("Released despite cancellation") } catch is CancellationError {}
        try await waiting.value
        precondition(!LabVoiceGate.needsPreparation)
        print("PASS Auto preparation, active speech, pending cancellation, inference protection and cancellation during release")
    }
}
